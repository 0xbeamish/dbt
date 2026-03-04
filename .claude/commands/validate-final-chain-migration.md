# Validate Final Chain Migration

Final-pass validation of a chain's NextGen migration. Focused on the current architecture: `additional_chain_metadata` VARIANT pattern, no override columns, slim Gold schemas via `gold_columns` macro.

**Context:** Prior validation reports may reference older patterns (override columns, individual L1 fee columns). This command produces a report reflecting the CURRENT architecture.

**Target audience:** Advanced data/software engineer familiar with medallion architecture and the `additional_chain_metadata` domain convention.

---

## Key References

- **Validation log:** `nextgen_dbt/documentation/migration_validation_reports/nextgen_god_pr_validation_log.md`
- **Domain conventions:** `nextgen_dbt/documentation/analyses/PR_3079_REVIEW_ANALYSIS.md` (Section 2)
- **Existing reports:** See `nextgen_dbt/documentation/migration_validation_reports/` for chain-specific reports
- **Reference implementations:** See Step 0.3 below

---

## Phase 0: Orientation

### Step 0.1: Identify Chain Context

Read the chain's models to establish:

```bash
# Provider and layer structure
ls nextgen_dbt/models/chains/evm/<chain>/
ls nextgen_dbt/models/chains/evm/<chain>/*/
```

Determine:
- **Provider:** Flipside, Goldsky, or Dune
- **Chain type:** L1 vs L2 (and if L2: OP Stack, ZK rollup, Arbitrum Nitro, ZKsync, etc.)
- **Silver status:** Active (enrichment needed) or deprecated (Bronze→Gold direct)
- **Special patterns:** Separate receipts (Linea), genesis tack-ins (Ethereum), decoded events (Tempo)

### Step 0.2: Read Existing Report (if any)

```bash
cat nextgen_dbt/documentation/migration_validation_reports/<chain>_migration_validation_report.md
```

If a report exists, note what it flagged. Many old reports flag missing override columns — these are now resolved by the `additional_chain_metadata` pattern and should be cleared.

### Step 0.3: Identify Reference Chain

Pick the right reference implementation for comparison. Discover available chains by provider:

```bash
# List all chains by provider
ls -d nextgen_dbt/models/chains/evm/*/flipside/ 2>/dev/null
ls -d nextgen_dbt/models/chains/evm/*/goldsky/ 2>/dev/null
ls -d nextgen_dbt/models/chains/evm/*/dune/ 2>/dev/null

# Check which fact types a reference chain has
ls nextgen_dbt/models/chains/evm/<reference>/<provider>/gold/

# Check chain config for architecture details (L1/L2, stack type)
grep -A10 "'<chain>'" nextgen_dbt/macros/config/evm_chains_config.sql
```

**Suggested starting points** (verify against actual implementations — these may evolve):

| Provider | Chain Type | Suggested Reference |
|----------|-----------|---------------------|
| Flipside | L1 | Ethereum |
| Flipside | L2 (OP Stack) | Optimism |
| Goldsky | L1 | Berachain or Story |
| Goldsky | L2 (OP Stack) | Ink |
| Goldsky | L2 (ZK) | Linea |
| Dune | L1 | Kaia |

For chain types not listed, find the closest match by provider + architecture in `evm_chains_config.sql`.

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Key Principle

The nextgen core pipeline (blocks, transactions, events, traces) captures the **complete provider feed**. Almost every legacy model is a derivation — it decodes, filters, or aggregates data that already exists in Gold. True data gaps where the provider feed is genuinely missing on-chain state are **rare** and follow the genesis pattern (Optimism, Ethereum).

**The question for each legacy model is: does the core pipeline need to change, or does this sit on top of it?**

### Step 1.1: Inventory Legacy Models

List both legacy locations:

```bash
ls models/staging/<chain>/ 2>/dev/null
find models/projects/<chain>/ -name "*.sql" 2>/dev/null | sort
```

Confirm the 4 core models (blocks, transactions, events, traces) exist in nextgen.

### Step 1.2: Data Gap vs. Derivation — Source Tracing

For each legacy model, **trace the upstream source** to determine if the underlying data is already in the nextgen Gold layer. Read the SQL and follow `ref()` / `source()` chains to the ultimate provider source.

#### The Source Tracing Test

| If the model ultimately reads from... | Then... | Placement |
|----------------------------------------|---------|-----------|
| `source('*_FLIPSIDE', 'fact_event_logs')` | Data IS in Gold events | **Derivation** — decoded events layer (post-Gold) |
| `source('*_FLIPSIDE', 'ez_decoded_event_logs')` | This is just decoded `fact_event_logs` | **Derivation** — decoded events layer |
| `source('*_FLIPSIDE', 'ez_native_transfers')` | This is just filtered `fact_traces` | **Derivation** — trace-derived layer (post-Gold) |
| `source('*_FLIPSIDE', 'ez_token_transfers')` | This is just decoded Transfer events from `fact_event_logs` | **Derivation** — decoded events layer |
| `source('*_FLIPSIDE', 'fact_transactions')` | Data IS in Gold transactions | **Derivation** — analytics layer |
| `source('*_FLIPSIDE', 'fact_traces')` | Data IS in Gold traces | **Derivation** — trace-derived layer |
| Hardcoded `VALUES` / `GENERATOR` | External data, never on-chain | **Seed CSV** — convert to `nextgen_dbt/models/dimensions/` |
| Queries a DIFFERENT chain (e.g., Ethereum for L1 cost) | Cross-chain observation | **Cross-chain pipeline** — separate concern |
| Data that predates the provider's feed (genesis, pre-migration) | Provider feed is genuinely incomplete | **TRUE DATA GAP** — stitch into Silver (genesis pattern) |

**IMPORTANT:** Don't be misled by Flipside's `ez_*` convenience views. `ez_decoded_event_logs`, `ez_native_transfers`, and `ez_token_transfers` are NOT independent data sources — they are pre-decoded/filtered views over `fact_event_logs` and `fact_traces`, which nextgen already ingests in full. A model that queries `ez_decoded_event_logs` is a derivation, not a data gap.

#### True Data Gaps (stitch early — genesis pattern)

A true data gap means the raw data is **NOT in the provider's feed** and querying Gold would return **silently incomplete results** without it. These must be stitched into the core pipeline at Silver via UNION.

**Known examples (all already handled in nextgen):**
- Optimism genesis stablecoin transfers (~178K synthetic Transfer events at 2021-11-11 regenesis)
- Ethereum genesis balances

**Indicators:** Represents on-chain state that predates the provider's event/trace feed. The provider started indexing after this state was established.

**Across Optimism and Arbitrum, every legacy model was traced — none are true data gaps** (except genesis, already handled). All are derivations. Expect the same pattern for most chains.

### Step 1.3: Classify and Document

For each legacy model category, document in the report:

1. **Data gap or derivation?** (with evidence — what source does it ultimately trace to?)
2. If derivation: which Gold table contains the raw data? (events, traces, transactions)
3. Nextgen placement:
   - **Decoded events layer** (post-Gold) — token transfers, stablecoin transfers, bridge events, DEX swaps, mints/burns, timeboost/auction fees, revenue events
   - **Trace-derived layer** (post-Gold) — native transfers, revenue vault transfers
   - **Seed CSVs** — hardcoded emission schedules, address dimensions, vesting parameters
   - **Analytics/metrics layer** — `ez_*_metrics`, retention, stablecoin rollups, supply rollups, adjusted DAU, view wrappers
   - **Cross-chain pipeline** — L1 data cost (Ethereum observation), cross-chain bridge volumes

Also note the **dependency chain for metrics parity**: Gold → decoded events (bottleneck) → transfers/bridge/DEX/revenue → metrics layer. The bottleneck is always the decoded events layer, not the core pipeline.

---

## Phase 2: RAW Layer Validation

### Step 2.1: Forbidden Pattern Scan

```bash
# NULL padding (FORBIDDEN in RAW)
grep -n "null::" nextgen_dbt/models/chains/evm/<chain>/*/raw/*.sql

# LOWER() (FORBIDDEN in RAW)
grep -in "lower(" nextgen_dbt/models/chains/evm/<chain>/*/raw/*.sql

# Computed columns (FORBIDDEN in RAW)
grep -n "::date as\|* 1e9\|md5(\|concat_ws" nextgen_dbt/models/chains/evm/<chain>/*/raw/*.sql
```

Any matches = FAIL.

### Step 2.2: Goldsky Phantom Column Check

For Goldsky chains, verify that every `parquet_raw:key` in the RAW model corresponds to a key that actually exists in the parquet. Check for documented phantom column removals (like Linea's `reward_type`, `error`, `trace_id`).

**Verification queries:**
```sql
-- List all keys in the parquet (run per asset type: blocks, transactions, logs)
SELECT DISTINCT f.key
FROM LANDING_DATABASE.PROD_LANDING.RAW_{CHAIN}_{ASSET}_PARQUET,
     LATERAL FLATTEN(input => parquet_raw) f
ORDER BY f.key;

-- Check native VARIANT types (INTEGER vs VARCHAR affects RAW casting)
SELECT parquet_raw:{key}, typeof(parquet_raw:{key})
FROM LANDING_DATABASE.PROD_LANDING.RAW_{CHAIN}_{ASSET}_PARQUET
LIMIT 5;
```

Every `parquet_raw:key` in the RAW SQL must appear in the `LATERAL FLATTEN` output. Any key in the parquet NOT extracted should be documented as intentionally omitted (with reason).

### Step 2.3: Cross-Provider RAW Comparison

Compare RAW column set against the reference chain for the same provider. Every difference must be explainable (chain-specific fields, phantom column removal, etc.).

---

## Phase 3: Bronze Layer Validation

### Step 3.1: Standard Transformation Checklist

| Transformation | Check |
|----------------|-------|
| LOWER() on all address columns | `grep -c "lower(" bronze_*.sql` |
| block_date computation | `grep "block_timestamp::date as block_date"` |
| Chain metadata cross join | `grep "gold_chains_metadata"` |
| source_row_hash (md5) | `grep "md5(concat_ws"` |
| source_unique_id | Present in all models |
| Gas price Gwei→Wei (Flipside only) | `* 1e9` on gas_price |

### Step 3.2: `additional_chain_metadata` Deep Dive (CRITICAL)

This is the main focus of this validation pass.

**For each Bronze model (blocks, transactions, events, traces), determine:**

1. **What expression is used?**
   - `null::variant as additional_chain_metadata` — Simple NULL (most chains/assets)
   - `object_construct_keep_null(...)` — Packed domains (L2 transactions, decoded events, etc.)

2. **If packed, which domains are present?**

   Rather than relying on a hardcoded expectation table (which drifts as new chains are onboarded), **check the reference chain's Bronze implementation directly:**

   ```bash
   # Find what the reference chain packs for each fact type
   grep -A10 "additional_chain_metadata" nextgen_dbt/models/chains/evm/<reference>/<provider>/bronze/bronze_<reference>_transactions.sql
   grep -A10 "additional_chain_metadata" nextgen_dbt/models/chains/evm/<reference>/<provider>/bronze/bronze_<reference>_blocks.sql
   ```

   **General principles:**
   - L2 transactions should pack `l1_settlement_data` if the provider exposes L1 fee fields
   - Blocks may pack `consensus` (difficulty, withdrawals, etc.) and/or `blobs` domains
   - Events and traces are typically `null` unless the chain has special patterns (e.g., pre-decoded events)
   - Compare the chain under review against its reference — every difference must be explained

3. **If `l1_settlement_data` is packed, verify ALL available L1 fee fields are included:**

   Don't rely on a hardcoded field list — providers add new fields over time (e.g., post-protocol-upgrade). Instead:

   ```bash
   # Check what L1 fee fields the reference chain packs
   grep -B2 -A10 "l1_settlement_data" nextgen_dbt/models/chains/evm/<reference>/<provider>/bronze/bronze_<reference>_transactions.sql

   # For Goldsky: discover available L1 fee fields in the parquet
   # SELECT DISTINCT f.key FROM LANDING_DATABASE.PROD_LANDING.RAW_{CHAIN}_TRANSACTIONS_PARQUET, LATERAL FLATTEN(input => parquet_raw) f WHERE f.key ILIKE '%l1%' ORDER BY f.key;
   ```

   The chain under review should include at minimum `l1_fee` (total L1 data posting fee) if the provider exposes it. Any L1 fee fields present in the reference but missing here → flag as P0.

4. **If `null`, verify this is correct:**
   - Is the chain an L1? → `null` is correct
   - Is the chain an L2 but the provider doesn't offer L1 fee fields? → `null` is correct, but document WHY
   - Is the chain an L2 and L1 fee fields exist in the source but aren't extracted? → **BUG** (flag as P0)

5. **Verify `additional_chain_metadata` is NOT in the source_row_hash computation.** The VARIANT should never be serialized for hashing (expensive, non-deterministic). Hash should use the underlying source fields directly.

### Step 3.3: Verify No Stale Override Columns

```bash
# These should NOT exist anywhere in the chain's models
grep -rn "has_override\|override_event_type\|override_decoded_log" \
  nextgen_dbt/models/chains/evm/<chain>/
```

Any matches = STALE CODE from pre-refactor. Must be removed.

### Step 3.4: Unique Key Validation

| Table | Expected |
|-------|----------|
| blocks | `"block_number"` (string) |
| transactions | `"transaction_hash"` (string) |
| events | `["transaction_hash", "event_index"]` (array) |
| traces | `["transaction_hash", "trace_index"]` (array) |

---

## Phase 4: Silver Layer Validation

### Step 4.1: Determine Silver Status

```bash
grep -l "enabled.*false\|enabled=false" nextgen_dbt/models/chains/evm/<chain>/*/silver/*.sql
```

**Do NOT rely on a hardcoded provider-to-Silver-status table** — Silver status varies by chain even within the same provider (e.g., genesis stitching, L1→L2 transitions, separate receipts). Instead, check the actual state:

```bash
# Check which Silver models are disabled for this chain
grep -l "enabled.*false\|enabled=false" nextgen_dbt/models/chains/evm/<chain>/*/silver/*.sql

# Check which Silver models are active (no enabled=false)
grep -L "enabled.*false\|enabled=false" nextgen_dbt/models/chains/evm/<chain>/*/silver/*.sql

# Compare against reference chain
grep -l "enabled.*false\|enabled=false" nextgen_dbt/models/chains/evm/<reference>/<provider>/silver/*.sql
```

**If Silver is active, document WHY** (tx address enrichment, genesis UNION, receipt join, L1→L2 transition stitch, etc.). If Silver is disabled but the reference chain's Silver is active, verify that the chain doesn't need the same enrichment.

### Step 4.2: Active Silver — Verify `additional_chain_metadata` Passthrough

If Silver is active, verify it carries `additional_chain_metadata` through from Bronze (or enriches it for decoded events):

```bash
grep "additional_chain_metadata" nextgen_dbt/models/chains/evm/<chain>/*/silver/*.sql
```

Expected: Either `e.additional_chain_metadata` (passthrough) or an `IFF(...)` / `object_construct_keep_null(...)` expression (enrichment).

### Step 4.3: Silver Hash Chaining

If Silver recomputes `source_row_hash`, verify it chains from Bronze hash (not re-serializing the VARIANT):

```
md5(concat_ws('|',
    e.source_row_hash,  -- Bronze hash chained
    coalesce(...),       -- New enriched fields
    ...
))
```

---

## Phase 5: Gold Layer Validation

### Step 5.1: Configuration Check

All Gold models must have:
- `materialized="incremental"`, `incremental_strategy="merge"`
- `cluster_by=["block_date"]`
- `snowflake_warehouse='NEXTGEN_<CHAIN>_SMALL'`
- `pre_hook=[dynamic_warehouse_prehook('NEXTGEN_<CHAIN>_SMALL', 'NEXTGEN_<CHAIN>_XL')]`

### Step 5.2: Gold Transactions — `additional_chain_metadata` Passthrough

**Verify Gold transactions pass through `additional_chain_metadata` as a VARIANT column (not unpacked):**

```bash
grep "additional_chain_metadata" nextgen_dbt/models/chains/evm/<chain>/*/gold/gold_<chain>_transactions.sql
```

**Expected:** The `gold_columns('evm', 'transactions')` macro handles this — it outputs `additional_chain_metadata` as a VARIANT passthrough. L1 fee extraction (if needed) happens downstream in the unified layer or analytics models, not in per-chain Gold.

> **Note:** `additional_chain_metadata` is passed through as VARIANT in all Gold models. L1 fee extraction happens downstream, not in per-chain Gold.

### Step 5.3: Gold Events/Traces/Blocks — `additional_chain_metadata` Passthrough

All Gold models should pass through `additional_chain_metadata` as a column (not unpack it):

```bash
grep "additional_chain_metadata" nextgen_dbt/models/chains/evm/<chain>/*/gold/*.sql
```

### Step 5.4: Verify No Stale Columns in Gold

Gold should NOT have:
- `has_override`, `override_event_type`, `override_decoded_log` (replaced by `additional_chain_metadata`)
- `builder_entity`, `builder_category` as separate columns in transactions (only in blocks)

### Step 5.5: Gold Schema Check — Verify Against `gold_columns` Macro

**Do NOT hardcode expected column lists in this skill.** The `gold_columns('evm', '<fact_type>')` macro is the single source of truth and may evolve. Instead:

1. Read the current macro output: `grep -A50 "'blocks'" nextgen_dbt/macros/config/gold_schema.sql` (repeat for transactions, events, traces)
2. Compile the Gold model: `dbt compile -s gold_<chain>_<asset>` and inspect the compiled SQL
3. Verify the compiled output matches the macro definition exactly

**Do not rely on hardcoded column counts.** Always verify against the macro directly — it is the single source of truth and evolves over time.

---

## Phase 6: Schema.yml Validation

### Step 6.1: File Existence

All 4 layers must have schema.yml (Silver even if deprecated):

```bash
ls nextgen_dbt/models/chains/evm/<chain>/*/*/schema.yml
```

### Step 6.2: `additional_chain_metadata` Documentation

Verify `additional_chain_metadata` is documented in Bronze and Gold schema.yml with chain-specific context:

```bash
grep -A2 "additional_chain_metadata" nextgen_dbt/models/chains/evm/<chain>/*/*/schema.yml
```

For chains with packed domains, the description should list what domains are present.
For chains with NULL, the description should explain why (e.g., "NULL for Linea — ZK rollup, L1 fee fields not in Goldsky parquet").

### Step 6.3: Test Definitions

At minimum, verify rowcount and FK tests exist between layers.

---

## Phase 7: Project Config + Seeds

Quick checks:

```bash
# dbt_project.yml — chain enabled with fact_types
grep -A5 "<chain>" nextgen_dbt/dbt_project.yml

# Chain seed
grep "<chain>" nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv

# Protocol contracts
grep "<chain>" nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv
```

Verify `enabled: true` and all 4 fact types listed (or document why fewer).

---

## Phase 8: Cross-Chain Consistency

### Step 8.1: Compare Bronze Schema vs Reference

```bash
# Compare column lists (transactions is the most complex)
diff <(grep "as " nextgen_dbt/models/chains/evm/<reference>/<provider>/bronze/bronze_<reference>_transactions.sql | \
       sed 's/.*as //' | sort) \
     <(grep "as " nextgen_dbt/models/chains/evm/<chain>/<provider>/bronze/bronze_<chain>_transactions.sql | \
       sed 's/.*as //' | sort)
```

Every difference must be explainable. Common legitimate differences:
- L1 fee fields (L2 only)
- Chain-specific fee fields
- Receipt fields (provider-dependent)

### Step 8.2: Compare `additional_chain_metadata` Packing vs Reference

If both chains are L2 OP Stack, their `additional_chain_metadata` should have the same domains. If one has `l1_blob_base_fee_scalar` and the other doesn't, investigate.

---

## Output: Validation Report

### If report exists: UPDATE it

Read the existing report, clear stale findings (override columns, old `enabled` issues), and rewrite with current state. Keep the same file.

### If report doesn't exist: CREATE it

Use the template from the Optimism report as a guide. Include:
- Phase results table
- `additional_chain_metadata` assessment (what domains, why NULL if NULL)
- Silver layer status and justification
- Cross-chain comparison findings
- Legacy model data gap vs. derivation assessment (`models/staging/<chain>/` + `models/projects/<chain>/`) — trace each model to its ultimate source, confirm no true data gaps, document nextgen placement (decoded events layer, trace-derived, seed, analytics, cross-chain)

**Save to:** `nextgen_dbt/documentation/migration_validation_reports/<chain>_migration_validation_report.md`

---

## Output: Validation Log

After writing/updating the report, append findings to the validation log:

**File:** `nextgen_dbt/documentation/migration_validation_reports/nextgen_god_pr_validation_log.md`

Add a section for this chain with:
- Link to the full report
- Overall status (PASS/FAIL/NEEDS REVIEW)
- Any P0/P1/P2 items as brief line items

### Severity Definitions

| Sev | Meaning | Action |
|-----|---------|--------|
| P0 | Breaks downstream consumers or causes silent data loss | Must fix before merge |
| P1 | Data gap or inconsistency that affects analytics accuracy | Should fix before merge |
| P2 | Informational / provider limitation / future improvement | Document and track |

ARGUMENTS: $ARGUMENTS
