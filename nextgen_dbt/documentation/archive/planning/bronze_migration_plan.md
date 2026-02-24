# Transactions Pipeline Migration Plan

Standardize all NextGen DBT models across the full RAW -> Bronze -> Silver -> Gold pipeline: no NULL-padding at Bronze, `additional_chain_metadata` VARIANT for chain-specific fields, consistent naming, slim Gold output.

## Layer Architecture

```
UPSTREAM SOURCE                RAW              BRONZE            SILVER             GOLD
(Flipside/Goldsky/Dune) ──▶  1:1 copy   ──▶  Standardize  ──▶  JOIN/UNION   ──▶  Selective unpack
                              No transforms    by provider       across sources     24-col slim schema
                              Type cast only   No NULL-pad       Receipt enrichment l1_fee top-level
                                               additional_chain_  Multi-provider      NULL-pad across chains
                                               metadata VARIANT   merge              Drop precision/sigs
```

| Layer | Responsibility | Rules |
|-------|---------------|-------|
| **RAW** | Exact 1:1 copy of source | No renames, no transforms, type casting only, preserve NULLs |
| **Bronze** | Provider normalization | Standardize column names, convert units, lowercase addresses, `additional_chain_metadata` for chain-specific fields, row hashing. **No NULL-padding.** |
| **Silver** | Cross-source integration | JOINs (e.g., Linea transactions + receipts), UNIONs (e.g., Ethereum + genesis). Only active where needed (2 of 16 chains). |
| **Gold** | Consumer-facing standard | 24-column slim schema. Selective unpack of `l1_fee` from `additional_chain_metadata`. NULL-pad across chains. Drop precision variants, signature fields, pipeline metadata. |

## Migration Order

**Asset-first strategy:** Migrate all chains for one asset type before moving to the next.

| Priority | Asset Type | Chains | Provider Coverage |
|----------|-----------|--------|-------------------|
| 1 | **transactions** | 16 chains | Flipside (6), Goldsky (7), Dune (3) |
| 2 | **blocks** | 14 chains | Flipside (6), Goldsky (6), Dune (2) |
| 3 | **events** | 15 chains | Flipside (6), Goldsky (7), Dune (2) |
| 4 | **traces** | 12 chains | Flipside (6), Goldsky (4), Dune (2) |
| 5 | **receipts** | 1 chain (Linea) | Goldsky only |
| 6 | **special** | genesis_transfers, tip20_transfers, backfill/missing_events | Various |

Within each asset type, migrate in this order:
1. Chains already on the new pattern (verify only)
2. Chains on old pattern needing refactor
3. New chains being added

## Per-Asset Migration Workflow

Each chain+asset migration follows these 4 steps. **Steps 1-2 can be parallelized across chains.**

### Step 1: Verify RAW against Upstream Source

**Goal:** Confirm RAW is a faithful 1:1 copy of the upstream table -- no missing columns, no extra columns.

Run the appropriate verification query per provider:

#### Flipside
```sql
-- Get upstream schema
DESCRIBE TABLE <chain>_flipside.core.fact_<asset_type>;

-- Example:
DESCRIBE TABLE polygon_flipside.core.fact_transactions;
DESCRIBE TABLE arbitrum_flipside.core.fact_blocks;
DESCRIBE TABLE ethereum_flipside.core.fact_event_logs;
DESCRIBE TABLE bsc_flipside.core.fact_traces;
```

#### Goldsky
```sql
-- Get upstream schema (extract keys from parquet VARIANT)
SELECT DISTINCT f.key
FROM landing_database.prod_landing.raw_<chain>_<asset_type>_parquet,
     LATERAL FLATTEN(input => parquet_raw) f
LIMIT 100;

-- Example:
SELECT DISTINCT f.key
FROM landing_database.prod_landing.raw_linea_transactions_parquet,
     LATERAL FLATTEN(input => parquet_raw) f
LIMIT 100;
```

#### Dune
```sql
-- Get upstream schema
DESCRIBE TABLE <chain>_dune.*.<asset_type>;

-- Example:
DESCRIBE TABLE sei_dune.raw.transactions;
DESCRIBE TABLE kaia_dune.raw.blocks;
```

**Compare output against the RAW model's SELECT list.** Check:
- [ ] Every upstream column is selected in RAW (except provider metadata like `inserted_timestamp`/`modified_timestamp`)
- [ ] RAW does not reference any columns that don't exist upstream
- [ ] Type casts are appropriate (no data transformation, no renames)

### Step 2: Fix RAW if Needed

If mismatches found in Step 1:
- **Missing columns:** Add them to RAW with appropriate type cast
- **Extra columns (don't exist upstream):** Remove from RAW
- **Wrong types:** Fix type cast

**RAW rules (never violate):**
- No renames (keep original field names)
- Type casting only (no `LOWER()`, no value conversions, no `COALESCE`)
- Preserve NULLs (no default values)
- Goldsky: Extract from `parquet_raw:field_name::type`
- Flipside: Direct column reference with type cast

### Step 3: Refactor Bronze to New Pattern

Apply the standardized Bronze pattern. The Bronze model should:

#### Structure
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(...) }}

-- Header comments describing provider, chain specifics, what's NOT available

with raw_<asset_type> as (
    select * from {{ ref("raw_<chain>_<asset_type>") }}
    where {{ build_date_cte_filter(...) }}
),

chain_assignment as (
    select artemis_chain_id, chain, vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = '<chain>' and is_current = true
),

-- [Goldsky only] converted_<asset_type> CTE for hex/decimal conversions

select
    -- Standardized columns (provider-normalized names, lowercased addresses, unit conversions)
    -- source_unique_id (from fact_<asset_type>_id for Flipside, id for Goldsky)
    -- additional_chain_metadata (VARIANT with chain-specific fields, NULL if none)
    -- Chain metadata (artemis_chain_id, chain, vm_type)
    -- Metadata (source_system, ingested_at, updated_at)
    -- source_row_hash (MD5 of mutable fields only)
from ...
cross join chain_assignment c
where {{ build_hash_based_filter(...) }}
```

#### Bronze Rules
- **No NULL-padding:** Only output columns that exist in RAW
- **`additional_chain_metadata`:** Bundle non-universal fields into structured VARIANT with domain sub-objects (see [Domain Reference](#additional_chain_metadata-domain-reference))
- **`source_unique_id`:** Rename provider's ID column (`fact_*_id` for Flipside, `id` for Goldsky, `hash_hex` for Dune)
- **Lowercase addresses:** `lower(from_address)`, `lower(to_address)`, `lower(receipt_contract_address)`
- **Unit conversion:** Flipside gas prices Gwei -> Wei (`* 1e9`), Goldsky hex -> number (`goldsky_hex_to_number` macro)
- **Row hash:** Include only mutable/correctable fields. Exclude immutable blockchain data and metadata columns. Use `normalize_numeric_for_hash` for FLOAT columns.

### Step 4: Update Schema Files

Update the corresponding `.yml` schema file inline with the SQL changes:
- Remove columns that were deleted (NULL-padded columns)
- Add new columns (`source_unique_id`, `additional_chain_metadata`)
- Update column descriptions where names changed
- Verify tests still apply (unique, not_null on `transaction_hash`, etc.)

---

## Silver Layer

Silver is only active where cross-source integration is needed. For transactions, **only 2 of 16 chains require active Silver models**. The remaining 14 chains pass directly from Bronze to Gold.

### Ethereum Silver: UNION with Genesis Transactions

**Model:** `silver_ethereum_transactions`
**Reason:** Ethereum has 8,893 genesis transactions (2015-07-30) stored in a separate Bronze model (`bronze_ethereum_genesis_transactions`). Silver UNIONs them with the main Bronze transactions.

**Key design decisions:**
- Explicit 38-column SELECT lists on both sides of the UNION (no `SELECT *`)
- Genesis side NULL-pads 12 missing columns: `origin_function_signature`, `tx_type`, `input_data`, `effective_gas_price` (set to `gas_price`), `cumulative_gas_used`, `max_fee_per_gas`, `max_priority_fee_per_gas`, `y_parity`, `access_list`, `r`, `s`, `v`
- Genesis UNION is **conditional on full-refresh only** (`{% if not is_incremental() %}`): genesis data is static and only needs to be loaded once
- On incremental runs, Silver reads only from `bronze_ethereum_transactions`

### Linea Silver: JOIN with Receipts

**Model:** `silver_linea_transactions`
**Reason:** Goldsky delivers Linea transaction and receipt data in separate parquet files. Bronze only has transaction data; Silver JOINs with `bronze_linea_receipts` to enrich.

**Fields enriched from receipts:**
- `gas_used` -- from `bronze_linea_receipts`
- `effective_gas_price` -- from receipts, with fallback to `gas_price`
- `receipt_contract_address` -- from receipts
- `tx_fee` / `tx_fee_precise` -- computed as `gas_used * effective_gas_price`

**Fields NULL-padded (genuinely missing from Goldsky Linea):**
- `tx_succeeded` -- receipt_status not in either parquet
- `cumulative_gas_used` -- not in either parquet

**Join type:** LEFT JOIN on `transaction_hash` (preserves transactions without receipts)

**Row hash:** Recomputed in Silver to include receipt fields, enabling Gold to detect receipt data changes.

---

## Gold Layer

Gold provides a consumer-facing **24-column slim schema** that is identical across all 16 chains (+ Monad). It selectively unpacks `l1_fee` from `additional_chain_metadata` for cross-chain L2 economics analysis, and drops everything else that is pipeline-internal.

### Gold Schema: 24 Columns

```sql
-- Core (15 columns)
block_number,
block_timestamp,
block_date,
transaction_hash,
from_address,
to_address,
origin_function_signature,
value,
tx_fee,
tx_succeeded,
gas_used,
effective_gas_price,
transaction_index,
chain,
artemis_chain_id,
-- Extended (5 columns)
tx_type,
gas_price,
max_fee_per_gas,
max_priority_fee_per_gas,
value_precise_raw,
-- Selectively unpacked (1 column)
additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee,  -- NULL for L1 chains
-- Transaction calldata (1 column)
input_data,
-- Operational (2 columns)
ingested_at,
source_row_hash
```

### What Gold Drops (vs Bronze)

| Dropped | Reason |
|---------|--------|
| `value_precise`, `tx_fee_precise` | Precision variants; `value_precise_raw` kept for downstream that needs it |
| `gas_limit`, `cumulative_gas_used` | Niche gas fields rarely queried |
| `nonce` | Transaction metadata, not needed for analytics |
| `y_parity`, `access_list`, `r`, `s`, `v` | Signature fields (Flipside only) |
| `receipt_contract_address` | Only present for some Goldsky chains |
| `source_unique_id` | Pipeline internal |
| `additional_chain_metadata` (full) | Replaced by selective `l1_fee` unpack |
| `vm_type`, `source_system`, `updated_at` | Pipeline metadata |

### Gold Source Routing

| Source | Chains | Notes |
|--------|--------|-------|
| **Bronze direct** (16 chains) | abstract, arbitrum, avalanche, bsc, hyperevm, kaia, monad, optimism, plasma, polygon, sei, soneium, story, tempo, unichain, worldchain | No Silver needed; Bronze has complete data |
| **Silver** (2 chains) | ethereum, linea | Ethereum: UNION with genesis. Linea: JOIN with receipts. |

All 18 Gold models are structurally identical (same 24 columns, same SQL template). The only differences are the warehouse name, schema, and whether the source CTE reads from `bronze_*` or `silver_*`.

---

## `additional_chain_metadata` Domain Reference

The `additional_chain_metadata` VARIANT column uses standardized domain sub-objects to organize chain-specific fields. Each domain groups semantically related fields.

### Domain Definitions

| Domain | Description | Fields | Chains |
|--------|-------------|--------|--------|
| **`l1_settlement_data`** | L1 settlement cost breakdown for L2 chains: scalars, gas, prices used to calculate the L1 fee component | `l1_fee`, `l1_fee_precise_raw`, `l1_fee_precise`, `l1_fee_scalar`, `l1_gas_used`, `l1_gas_price`, `l1_base_fee_scalar`, `l1_blob_base_fee`, `l1_blob_base_fee_scalar`, `l1_block_number`, `l1_timestamp`, `l1_tx_origin` | optimism, arbitrum, monad, plasma, soneium, tempo, unichain, worldchain, abstract, hyperevm |
| **`l1_to_l2_deposits_data`** | L1->L2 deposit transaction fields: ETH minted on L2 and deposit source identifier | `mint`, `mint_precise_raw`, `mint_precise`, `source_hash` | optimism |
| **`blobs`** | EIP-4844 blob transaction fields: versioned hashes, gas usage, and pricing | `blob_versioned_hashes`, `max_fee_per_blob_gas`, `blob_gas_used`, `blob_gas_price` | ethereum, bsc, abstract, hyperevm, plasma, soneium, story, tempo, unichain, worldchain |
| **`chain_specific_fees`** | Chain-unique fee mechanism fields that don't fit other domains | `timeboosted` (Arbitrum), `fee_payer` (Kaia), `priority_fee_per_gas` (Kaia, Monad, Sei) | arbitrum, kaia, monad, sei |
| **`eip7702_delegation_data`** | EIP-7702 account abstraction authorization list | `authorization_list` | ethereum, monad |
| **`receipt_metadata`** | Extra receipt fields not in the standard receipt schema | `receipt_root_hash` | abstract |
| **`ingestion_metadata`** | Snowpipe ingestion tracking fields | `filename`, `load_timestamp_utc` | plasma |

### Field Renames (RAW -> Bronze)

The following fields were renamed during Bronze standardization to use consistent naming:

| RAW Field Name | Bronze Domain Field | Chains Affected | Reason |
|----------------|-------------------|-----------------|--------|
| `gas_used_for_l1` | `l1_gas_used` | arbitrum | Standardize to `l1_*` prefix |
| `receipt_l1_fee` | `l1_fee` | Goldsky chains | Strip `receipt_` prefix |
| `receipt_l1_gas_used` | `l1_gas_used` | Goldsky chains | Strip `receipt_` prefix |
| `receipt_l1_gas_price` | `l1_gas_price` | Goldsky chains | Strip `receipt_` prefix |
| `receipt_l1_fee_scalar` | `l1_fee_scalar` | Goldsky chains | Strip `receipt_` prefix |
| `receipt_l1_blob_base_fee` | `l1_blob_base_fee` | Goldsky chains | Strip `receipt_` prefix |
| `receipt_l1_blob_base_fee_scalar` | `l1_blob_base_fee_scalar` | worldchain, soneium, unichain | Strip `receipt_` prefix |
| `receipt_l1_base_fee_scalar` | `l1_base_fee_scalar` | worldchain, soneium, unichain | Strip `receipt_` prefix |
| `filename_snowpipe` | `filename` | plasma | Simplified name |
| `load_timestamp_utc_snowpipe` | `load_timestamp_utc` | plasma | Simplified name |

### Domain Name Standardization History

The following domain names were changed during the standardization pass (commit `060db1d`):

| Old Domain Name | New Standardized Name | Reason |
|----------------|----------------------|--------|
| `l1` | `l1_settlement_data` | Descriptive: clarifies these are settlement cost fields |
| `fees` | `chain_specific_fees` | Disambiguate from standard tx_fee |
| `deposits` | `l1_to_l2_deposits_data` | Descriptive: clarifies direction and mechanism |
| `receipt` | `receipt_metadata` | Consistent `_metadata` suffix |
| `snowpipe` | `ingestion_metadata` | Pipeline-agnostic name |
| `eip7702` | `eip7702_delegation_data` | Descriptive: clarifies what the EIP does |
| `blobs` | `blobs` | *(unchanged -- already clear)* |

### Chains with NULL `additional_chain_metadata`

These chains have no chain-specific fields beyond the universal Bronze columns:

| Chain | Provider | Reason |
|-------|----------|--------|
| avalanche | Flipside | L1 chain, no extras |
| polygon | Flipside | L1 chain, no extras |
| linea | Goldsky | L1 fees not available from Goldsky Linea parquet |
| eth genesis | Flipside | Minimal genesis transaction set |

---

## Parallelization Strategy

### Use Agent Teams, NOT Standalone Subagents

**CRITICAL:** Chain migrations MUST use the Claude Code Agent Teams workflow (`TeamCreate` + `TaskCreate` + `SendMessage`), NOT standalone subagents (`Task` tool without `team_name`). This requirement exists because:

- **Visibility:** The shared task list (Ctrl+T) shows the user real-time progress across all chains
- **Coordination:** Teammates can message each other and the lead, enabling the coordinator to review and redirect mid-flight
- **Task tracking:** Each migration step is a trackable task with status (`pending` → `in_progress` → `completed`)
- **Accountability:** Tasks have owners, so it's clear which agent is responsible for what
- **RAW verification enforcement:** The coordinator can see whether Step 1 (Verify RAW) was completed before Step 3 (Bronze), preventing agents from skipping validation

Agent teams require `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` in settings (already enabled in this repo).

**Anti-pattern (DO NOT DO THIS):**
```
# WRONG: Standalone subagents — no shared task list, no messaging, no progress tracking
Task(subagent_type="general-purpose", prompt="Migrate Story transactions...")
Task(subagent_type="general-purpose", prompt="Migrate Unichain transactions...")
```

**Correct pattern (USE THIS):**
```
# RIGHT: Agent team with shared task list and inter-agent communication
TeamCreate(team_name="chain-migration")
TaskCreate(subject="Migrate Story transactions", description="...")
TaskCreate(subject="Migrate Unichain transactions", description="...")
Task(subagent_type="general-purpose", team_name="chain-migration", name="chain-story", prompt="...")
Task(subagent_type="general-purpose", team_name="chain-migration", name="chain-unichain", prompt="...")
TaskUpdate(taskId="1", owner="chain-story", status="in_progress")
TaskUpdate(taskId="2", owner="chain-unichain", status="in_progress")
```

### One Agent Per Chain (End-to-End)

Each chain is assigned to a single team agent that owns the full pipeline end-to-end. The agent handles all layers (RAW → Bronze → Silver → Gold), all research, and all inline documentation for its chain. Agents can spawn local sub-agents internally if that makes steps more efficient (e.g., parallel web research + file editing).

```
+-------------------------------------------------------------+
| COORDINATOR (team lead)                                     |
|  Tool: TeamCreate(team_name="chain-migration")              |
|  Tool: TaskCreate(...) for each chain                       |
|  Tool: TaskUpdate(...) to assign owners                     |
|  Tool: SendMessage(type="message", ...) to communicate      |
|  - Reviews outputs, handles cross-chain decisions            |
+-------------------------------------------------------------+
|                                                             |
|  +----------------+  +----------------+  +----------------+ |
|  | chain-abstract |  | chain-arbitrum |  | chain-bsc      | |
|  | (Goldsky)      |  | (Flipside)     |  | (Flipside)     | |
|  |                |  |                |  |                | |
|  | 1. Verify RAW  |  | 1. Verify RAW  |  | 1. Verify RAW  | |
|  | 2. Fix RAW     |  | 2. Fix RAW     |  | 2. Fix RAW     | |
|  | 3. Bronze+yml  |  | 3. Bronze+yml  |  | 3. Bronze+yml  | |
|  | 4. Silver (if) |  | 4. Silver (if) |  | 4. Silver (if) | |
|  | 5. Gold        |  | 5. Gold        |  | 5. Gold        | |
|  | 6. Research    |  | 6. Research    |  | 6. Research    | |
|  |    field docs  |  |    field docs  |  |    field docs  | |
|  | 7. Inline docs |  | 7. Inline docs |  | 7. Inline docs | |
|  | 8. Report      |  | 8. Report      |  | 8. Report      | |
|  +----------------+  +----------------+  +----------------+ |
|                                                             |
|  +----------------+  +----------------+  ... (16+ chains)   |
|  | chain-ethereum |  | chain-linea    |                     |
|  | (Flipside)     |  | (Goldsky)      |                     |
|  |                |  |                |                     |
|  | + Silver UNION |  | + Silver JOIN  |                     |
|  |   w/ genesis   |  |   w/ receipts  |                     |
|  +----------------+  +----------------+                     |
|                                                             |
+-------------------------------------------------------------+
```

### Coordinator Workflow (Step-by-Step)

The coordinator (team lead) follows this exact sequence:

#### 1. Create the team
```
TeamCreate(team_name="chain-migration-<asset_type>", description="Migrate <asset_type> pipeline for N chains")
```

#### 2. Create one task per chain
```
TaskCreate(
    subject="Migrate <chain> <asset_type> (RAW → Gold)",
    description="Full end-to-end migration for <chain> (<provider>). Chain type: <L1|L2>. Steps: verify RAW, fix RAW, refactor Bronze + schema, Silver (if needed), Gold 24-col slim, research field docs, inline docs, report.",
    activeForm="Migrating <chain> <asset_type>"
)
```

Include in the description:
- Chain name and provider (Flipside/Goldsky/Dune)
- L1 vs L2 (determines `additional_chain_metadata` domains)
- Any chain-specific details (receipt splits, genesis data, etc.)
- Reference template chain to use (e.g., "Use Soneium Bronze as template")

#### 3. Spawn one teammate per chain
```
Task(
    subagent_type="general-purpose",
    team_name="chain-migration-<asset_type>",
    name="chain-<chain_name>",
    prompt="<detailed migration instructions with all 8 steps>"
)
```

Use `name="chain-<chain_name>"` so agents are identifiable in the task list and messaging.

#### 4. Assign tasks to teammates
```
TaskUpdate(taskId="<id>", owner="chain-<chain_name>", status="in_progress")
```

#### 5. Monitor progress
- Teammates send messages via `SendMessage` when they complete steps or encounter issues
- Idle notifications arrive automatically when a teammate finishes a turn
- Use `TaskList` to check overall status
- Use `SendMessage(type="message", recipient="chain-<name>", ...)` to redirect agents if needed

#### 6. Review and finalize
- Check for cross-chain consistency (same domain names, same field names)
- Verify all tasks are `completed`
- Commit and push

#### 7. Clean up
```
SendMessage(type="shutdown_request", recipient="chain-<chain_name>", content="Migration complete")
# After all teammates shut down:
TeamDelete()
```

### Per-Chain Agent Workflow

Each chain agent executes these steps sequentially within its chain, but all chain agents run in parallel with each other. **Steps must not be skipped** — especially Step 1 (Verify RAW), which ensures the RAW model matches the actual upstream source.

#### Step 1: Verify RAW (MANDATORY — DO NOT SKIP)
- Run the provider-specific query via Bash + SnowSQL to get the actual upstream column list:
  - **Flipside:** `DESCRIBE TABLE <chain>_flipside.core.fact_<asset_type>;`
  - **Goldsky:** `SELECT DISTINCT f.key FROM landing_database.prod_landing.raw_<chain>_<asset_type>_parquet, LATERAL FLATTEN(input => parquet_raw) f LIMIT 100;`
  - **Dune:** `DESCRIBE TABLE <chain>_dune.*.<asset_type>;`
- Read the RAW model SQL file
- Compare column lists: upstream source vs RAW SELECT list
- Report: `{chain}_{asset}: OK` or `{chain}_{asset}: MISMATCH — missing: [...], extra: [...]`
- **Every column in RAW must exist in the upstream source.** Phantom columns (extracting parquet keys that don't exist) silently return NULL and must be removed.
- Use `TaskUpdate` to mark sub-progress, use `SendMessage` to report findings to coordinator

#### Step 2: Fix RAW (if needed)
- Add missing columns, remove extras, fix type casts
- Follow RAW rules (no renames, type cast only, preserve NULLs)

#### Step 3: Refactor Bronze + Schema
- Read a reference template for the same provider (see [Reference Templates](#reference-new-pattern-templates))
- Read the RAW model to know what columns are available
- Write the refactored Bronze model following the new pattern
- Determine which fields go into `additional_chain_metadata` and assign domains
- Update the corresponding `.yml` schema file
- Add `source_row_hash` with appropriate mutable fields

#### Step 4: Silver (only if needed)
- **Ethereum:** UNION with genesis transactions (conditional on full-refresh)
- **Linea:** LEFT JOIN with receipts for gas_used, tx_fee, effective_gas_price
- **All others:** Skip — Bronze feeds Gold directly

#### Step 5: Gold
- Create/update the 24-column slim Gold model
- Source from Silver (if Step 4 applied) or Bronze (otherwise)
- Unpack `additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee`

#### Step 6: Research Field Documentation
- Use WebSearch + WebFetch to look up chain-specific field definitions
- Find authoritative sources: EIP specs, OP Stack docs, Arbitrum docs, chain docs
- Compile concise definitions with source URLs
- The agent may spawn local sub-agents to parallelize research across domains

#### Step 7: Add Inline Documentation
- Add domain-level comments above `object_construct_keep_null`
- Add field-level inline comments next to each metadata field
- Cite sources in the commit or report

#### Step 8: Report to Coordinator
- Use `SendMessage(type="message", recipient="<coordinator>")` with: files changed, columns added/removed, domains created, sources cited
- Use `TaskUpdate(taskId="<id>", status="completed")` to mark the task done

### Parallelization Rules

1. **No cross-chain dependencies:** Each chain agent is fully independent. No agent needs to wait on another chain's agent.
2. **Within-chain serialization:** Steps 1-8 run sequentially within a chain (RAW must be verified before Bronze, Bronze before Gold, etc.)
3. **Step 1 is non-negotiable:** Agents MUST run the upstream verification query before making any file edits. Skipping this leads to phantom columns that silently return NULL.
4. **Local sub-agents:** Chain agents may spawn local sub-agents for I/O-heavy steps (e.g., parallel web research for field definitions while editing files)
5. **Batch size:** Launch up to 16 chain agents simultaneously. If resource-constrained, batch by provider (Flipside 6, Goldsky 7, Dune 3)

---

## Current Migration Status

### Transactions

| Chain | Provider | RAW | Bronze | Silver | Gold | Notes |
|-------|----------|-----|--------|--------|------|-------|
| abstract | goldsky | Done | Done | N/A | Done | `receipt_metadata` domain (receipt_root_hash) |
| arbitrum | flipside | Done | Done | N/A | Done | gas_price_bid -> gas_price, gas_price_paid -> effective_gas_price |
| avalanche | flipside | Done | Done | N/A | Done | L1 chain, no `additional_chain_metadata` |
| bsc | flipside | Done | Done | N/A | Done | `blobs` domain |
| ethereum | flipside | Done | Done | Done (UNION genesis) | Done | `blobs` + `eip7702_delegation_data` domains |
| eth genesis | flipside | Done | Done | *(via ethereum Silver)* | *(via ethereum Gold)* | 8,893 rows, minimal schema |
| hyperevm | goldsky | Done | Done | N/A | Done | L2 with `l1_settlement_data` + `blobs` |
| kaia | dune | Done | Done | N/A | Done | `chain_specific_fees` domain (fee_payer, priority_fee_per_gas) |
| linea | goldsky | Done | Done | Done (JOIN receipts) | Done | Missing receipt data in Bronze, enriched in Silver |
| monad | dune | Done | Done | N/A | Done | L2 + EIP-7702; `l1_settlement_data` + `chain_specific_fees` + `eip7702_delegation_data` |
| optimism | flipside | Done | Done | N/A | Done | `l1_settlement_data` + `l1_to_l2_deposits_data` domains |
| plasma | goldsky | Done | Done | N/A | Done | `ingestion_metadata` domain (snowpipe tracking) |
| polygon | flipside | Done | Done | N/A | Done | L1 chain, no `additional_chain_metadata` |
| sei | dune | Done | Done | N/A | Done | `chain_specific_fees` domain (priority_fee_per_gas) |
| soneium | goldsky | Done | Done | N/A | Done | `l1_settlement_data` + `blobs` domains |
| tempo | goldsky | Done | Done | N/A | Done | `l1_settlement_data` + `blobs` domains |
| story | goldsky | Done | Done | N/A | Done | L1 chain; `blobs` domain only |
| unichain | goldsky | Done | Done | N/A | Done | `l1_settlement_data` + `blobs` domains |
| worldchain | goldsky | Done | Done | N/A | Done | `l1_settlement_data` + `blobs`; extra L1 scalars |

### Blocks

| Chain | Provider | Pattern | Status |
|-------|----------|---------|--------|
| All chains | Various | ? | Needs review |

### Events

| Chain | Provider | Pattern | Status |
|-------|----------|---------|--------|
| All chains | Various | ? | Needs review |

### Traces

| Chain | Provider | Pattern | Status |
|-------|----------|---------|--------|
| All chains | Various | ? | Needs review |

---

## Reference: New Pattern Templates

Use these as the "source of truth" when refactoring:

### Bronze Templates

| Provider | Asset | Template File | Notes |
|----------|-------|--------------|-------|
| Flipside | transactions | `avalanche/flipside/bronze/bronze_avalanche_transactions.sql` | L1, no extras |
| Flipside | transactions | `optimism/flipside/bronze/bronze_optimism_transactions.sql` | L2, has `l1_settlement_data` + `l1_to_l2_deposits_data` |
| Flipside | transactions | `arbitrum/flipside/bronze/bronze_arbitrum_transactions.sql` | L2, has `l1_settlement_data` + `chain_specific_fees` |
| Flipside | transactions | `ethereum/flipside/bronze/bronze_ethereum_transactions.sql` | L1, has `blobs` + `eip7702_delegation_data` |
| Goldsky | transactions | `plasma/goldsky/bronze/bronze_plasma_transactions.sql` | Has `ingestion_metadata` + `l1_settlement_data` + `blobs` |
| Goldsky | transactions | `abstract/goldsky/bronze/bronze_abstract_transactions.sql` | Has `receipt_metadata` + `l1_settlement_data` + `blobs` |
| Goldsky | transactions | `story/goldsky/bronze/bronze_story_transactions.sql` | L1, `blobs` only (no `l1_settlement_data`) |
| Goldsky | transactions | `unichain/goldsky/bronze/bronze_unichain_transactions.sql` | L2 OP Stack, `l1_settlement_data` + `blobs` |
| Goldsky | transactions | `linea/goldsky/bronze/bronze_linea_transactions.sql` | Missing receipt data (Silver JOIN required) |
| Dune | transactions | `kaia/dune/bronze/bronze_kaia_transactions.sql` | L1, `chain_specific_fees` (fee delegation) |
| Dune | transactions | `monad/dune/bronze/bronze_monad_transactions.sql` | L2 with `l1_settlement_data` + `chain_specific_fees` + `eip7702_delegation_data` |

### Silver Templates

| Chain | Template File | Pattern |
|-------|--------------|---------|
| Ethereum | `ethereum/flipside/silver/silver_ethereum_transactions.sql` | UNION with genesis (conditional on full-refresh) |
| Linea | `linea/goldsky/silver/silver_linea_transactions.sql` | LEFT JOIN with receipts |

### Gold Template

All Gold models follow the same 24-column slim template. Use any Gold model as reference:
- `avalanche/flipside/gold/gold_avalanche_transactions.sql` (reads from Bronze)
- `ethereum/flipside/gold/gold_ethereum_transactions.sql` (reads from Silver)

---

## Common Pitfalls

1. **Bronze references non-existent RAW columns:** Always verify RAW schema before editing Bronze. This causes `--full-refresh` failures.
2. **Goldsky OBJECT_KEYS sampling:** `OBJECT_KEYS` only samples one row. Use `SELECT DISTINCT f.key FROM LATERAL FLATTEN` for reliable column discovery.
3. **Flipside Gwei vs Wei:** Flipside provides gas prices in Gwei. Always multiply by `1e9` in Bronze.
4. **Hash changes on refactor:** Changing the row hash formula means ALL rows will be "changed" on the next incremental run. Plan for a `--full-refresh` after schema changes.
5. **NULL in hash:** `COALESCE(null_column::varchar, '')` ensures NULL-padded columns that are removed don't change the hash behavior. But removing them from the hash still changes existing hashes.
6. **Gold l1_fee extraction path:** Always use `additional_chain_metadata:l1_settlement_data:l1_fee::float`. The old path `additional_chain_metadata:l1:l1_fee` no longer works after domain standardization.
7. **Dune timezone:** Dune `block_time` is in `America/Los_Angeles`. Always `convert_timezone('America/Los_Angeles', 'UTC', block_time)` in Bronze.
8. **Goldsky receipt-split chains:** Linea (and potentially future chains) deliver receipts separately. Check if `receipt_gas_used` exists in RAW before assuming it's available in Bronze.
