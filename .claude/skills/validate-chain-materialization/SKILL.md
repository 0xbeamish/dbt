---
name: validate-chain-materialization
description: Use when validating a chain's nextgen materialization — checks RAW/Bronze/Silver/Gold layers, additional_chain_metadata packing, cross-chain schema compatibility, UNION ALL alignment, protocol contracts, and functional correctness.
---

# Validate Chain Materialization

Comprehensive validation of a chain's NextGen migration. Focused on the current architecture: `additional_chain_metadata` VARIANT pattern, no override columns, slim Gold schemas via `gold_columns` macro.

**Context:** Prior validation reports may reference older patterns (override columns, individual L1 fee columns). This command produces a report reflecting the CURRENT architecture.

**Target audience:** Advanced data/software engineer familiar with medallion architecture and the `additional_chain_metadata` domain convention.

---

## Key References

- **Validation log:** `nextgen_dbt/documentation/migration_validation_reports/nextgen_god_pr_validation_log.md`
- **Domain conventions:** `nextgen_dbt/documentation/analyses/PR_3079_REVIEW_ANALYSIS.md` (Section 2)
- **Existing chain reports:** See `nextgen_dbt/documentation/migration_validation_reports/chains/`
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
cat nextgen_dbt/documentation/migration_validation_reports/chains/<chain>_migration_report.md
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

### Step 1.3: Tack-In File Analysis

```bash
grep -l "genesis\|backfill\|historical\|pre_launch\|airdrop\|initial" models/staging/<chain>/*.sql 2>/dev/null
```

**If tack-in files exist, verify:**
1. RAW layer model created for tack-in data
2. Bronze layer model created with matching schema
3. Silver layer UNIONs tack-in with core data
4. Tack-in only included on `--full-refresh` (skip on incremental)

**Reference:** Ethereum's genesis transactions pattern.

### Step 1.4: Classify and Document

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

### Step 2.0: Verify Source Access

Before validating RAW models, confirm source data and warehouses are accessible.

**Flipside:**
```sql
SHOW DATABASES LIKE '<CHAIN>_FLIPSIDE';
SHOW TABLES IN <CHAIN>_FLIPSIDE.CORE;
```

**Dune** (database/schema varies — check sources.yml):
```sql
SHOW DATABASES LIKE '<DB_NAME>';
SHOW TABLES IN <DB>.<SCHEMA>;
```

**Goldsky:**
```sql
SHOW TABLES LIKE 'raw_<chain>%' IN LANDING_DATABASE.PROD_LANDING;
```

**All providers:**
```sql
SHOW WAREHOUSES LIKE 'NEXTGEN_<CHAIN>%';
```

Also verify sources.yml exists and references correct database/schema/tables:
```bash
cat nextgen_dbt/models/chains/evm/<chain>/*/raw/*sources*.yml
```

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

### Step 2.2: RAW vs Upstream Column Validation

Verify that every column in the upstream source exists in the RAW model AND every RAW column exists upstream. This prevents silent data loss (missing columns) and phantom columns (NULL silently).

#### For Flipside/Dune (structured tables):

```sql
-- Get upstream columns for each asset
SELECT column_name, data_type
FROM <CHAIN>_FLIPSIDE.INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'CORE'
  AND table_name IN ('FACT_BLOCKS', 'FACT_TRANSACTIONS', 'FACT_EVENT_LOGS', 'FACT_TRACES')
ORDER BY table_name, ordinal_position;
```

Compare against RAW model columns:
```bash
grep -oP '(?<=as )\w+' nextgen_dbt/models/chains/evm/<chain>/<provider>/raw/raw_<chain>_blocks.sql | sort
```

**Automated mismatch detection** (after compiling RAW to dev):
```sql
WITH upstream AS (
    SELECT lower(column_name) as col
    FROM <UPSTREAM_DB>.INFORMATION_SCHEMA.COLUMNS
    WHERE table_schema = '<SCHEMA>' AND table_name = '<TABLE>'
),
raw_model AS (
    SELECT lower(column_name) as col
    FROM RAW.INFORMATION_SCHEMA.COLUMNS
    WHERE table_schema = '<CHAIN>' AND table_name = 'RAW_<CHAIN>_<ASSET>'
)
SELECT 'IN_UPSTREAM_NOT_IN_RAW' as status, u.col
FROM upstream u LEFT JOIN raw_model r ON u.col = r.col WHERE r.col IS NULL
UNION ALL
SELECT 'IN_RAW_NOT_IN_UPSTREAM' as status, r.col
FROM raw_model r LEFT JOIN upstream u ON r.col = u.col WHERE u.col IS NULL
    AND r.col NOT IN ('ingested_at', 'updated_at')
ORDER BY status, col;
```

#### For Goldsky (parquet VARIANT):

```sql
-- List all keys in the parquet (run per asset type)
SELECT DISTINCT f.key
FROM LANDING_DATABASE.PROD_LANDING.RAW_{CHAIN}_{ASSET}_PARQUET,
     LATERAL FLATTEN(input => parquet_raw) f
ORDER BY f.key;

-- Check native VARIANT types (INTEGER vs VARCHAR affects RAW casting)
SELECT parquet_raw:{key}, typeof(parquet_raw:{key})
FROM LANDING_DATABASE.PROD_LANDING.RAW_{CHAIN}_{ASSET}_PARQUET
LIMIT 5;
```

Every `parquet_raw:key` in the RAW SQL must appear in the `LATERAL FLATTEN` output. **GOTCHA:** `parquet_raw:nonexistent_key` silently returns NULL — always verify with FLATTEN.

### Step 2.3: Cross-Provider RAW Comparison

Compare RAW column set against the reference chain for the same provider. Every difference must be explainable (chain-specific fields, phantom column removal, etc.).

```bash
diff <(grep -oP '(?<=as )\w+' nextgen_dbt/models/chains/evm/<reference>/<provider>/raw/raw_<reference>_blocks.sql | sort) \
     <(grep -oP '(?<=as )\w+' nextgen_dbt/models/chains/evm/<chain>/<provider>/raw/raw_<chain>_blocks.sql | sort)
```

Repeat for transactions, events, traces.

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

   Don't rely on a hardcoded field list — providers add new fields over time. Instead:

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

### Step 3.5: NULL Padding Documentation

If Bronze has NULL-padded columns, verify each has a comment explaining WHY:

```bash
grep -n "null::" nextgen_dbt/models/chains/evm/<chain>/*/bronze/*.sql
```

For each NULL-padded column:
- Column doesn't exist in source (confirmed via Phase 2.2)
- Column is needed for cross-chain schema compatibility
- Comment explains the reason (e.g., "EIP-4844 not supported on this chain")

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

### Step 5.2: Gold `additional_chain_metadata` Passthrough

**Verify all Gold models pass through `additional_chain_metadata` as a VARIANT column (not unpacked):**

```bash
grep "additional_chain_metadata" nextgen_dbt/models/chains/evm/<chain>/*/gold/*.sql
```

The `gold_columns('evm', '<fact_type>')` macro handles this — it outputs `additional_chain_metadata` as a VARIANT passthrough. L1 fee extraction (if needed) happens downstream in the unified layer or analytics models, not in per-chain Gold.

### Step 5.3: Verify No Stale Columns in Gold

Gold should NOT have:
- `has_override`, `override_event_type`, `override_decoded_log` (replaced by `additional_chain_metadata`)
- `builder_entity`, `builder_category` as separate columns in transactions (only in blocks)

### Step 5.4: Gold Schema Check — Verify Against `gold_columns` Macro

**Do NOT hardcode expected column lists in this skill.** The `gold_columns('evm', '<fact_type>')` macro is the single source of truth and may evolve. Instead:

1. Read the current macro output: `grep -A50 "'blocks'" nextgen_dbt/macros/config/gold_schema.sql` (repeat for transactions, events, traces)
2. Compile the Gold model: `dbt compile -s gold_<chain>_<asset>` and inspect the compiled SQL
3. Verify the compiled output matches the macro definition exactly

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

### Step 6.3: Standard Column Documentation

Verify standard columns have consistent descriptions across schema.yml files. Spot-check key columns: `block_number`, `transaction_hash`, `artemis_chain_id`, `source_row_hash`.

### Step 6.4: Test Definitions

At minimum, verify rowcount and FK tests exist between layers. Gold layer should have uniqueness tests on primary keys and not-null tests on required columns.

---

## Phase 7: Project Config, Seeds & Contracts

### Step 7.1: dbt_project.yml Check

```bash
grep -A5 "<chain>" nextgen_dbt/dbt_project.yml
```

Verify `enabled: true` and all 4 fact types listed (or document why fewer).

### Step 7.2: Chain Seed Validation

```bash
grep "<chain>" nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv
```

**Web research validation** — verify each field against authoritative sources:

| Field | Validation Source |
|-------|-------------------|
| `chain_id_reference` | ChainList.org, block explorer (numeric for EVM, string ID for non-EVM) |
| `native_token_symbol` | CoinGecko, block explorer |
| `native_token_decimals` | Token contract, CoinGecko |
| `coingecko_id` | CoinGecko API |
| `block_explorer_url` | Direct verification |
| `settlement_chain_id` (L2s) | Official documentation |
| `tech_stack` (L2s) | Official documentation |

Also compare with legacy code if available:
```bash
grep -r "chain_id\|decimals\|symbol" models/staging/<chain>/ 2>/dev/null
```

### Step 7.3: Protocol Contracts Deep Validation

```bash
grep "<chain>" nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv
```

**For each contract address:**

1. **Format check:** lowercase, 42 characters (0x + 40 hex)
2. **Verify against block explorer:** contract exists, token symbol matches, decimals match
3. **Classification check:** correct `contract_type`, `contract_subtype`, `asset_class`

**Protocol code cross-check** — verify every unique protocol_code exists in protocols_seed.csv:

```bash
# Get unique protocol_codes for this chain
grep "<chain>" nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv | cut -d',' -f1 | sort -u

# Check each exists in protocols_seed
for protocol in <list>; do
  grep "^$protocol," nextgen_dbt/models/dimensions/protocols/seeds/protocols_seed.csv || echo "MISSING: $protocol"
done
```

If a protocol is MISSING, add to `protocols_seed.csv` with: `protocol_code`, `protocol_name`, `protocol_type`, `category_code`, CoinGecko ID if available.

### Step 7.4: Sources.yml Verification

```bash
cat nextgen_dbt/models/chains/evm/<chain>/*/raw/*sources*.yml
```

Verify database name, schema, and all required tables are listed.

---

## Phase 8: Cross-Chain Consistency

### Step 8.1: Compare Bronze Schema vs Reference

```bash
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

### Step 8.3: UNION ALL Schema Compatibility

Run lightweight UNION ALL tests to verify Gold schemas are compatible across chains:

```sql
-- Transactions
SELECT * FROM GOLD.ETHEREUM.FACT_TRANSACTIONS
UNION ALL
SELECT * FROM GOLD.<CHAIN>.FACT_TRANSACTIONS
LIMIT 1;

-- Events
SELECT * FROM GOLD.ETHEREUM.FACT_EVENTS
UNION ALL
SELECT * FROM GOLD.<CHAIN>.FACT_EVENTS
LIMIT 1;

-- Blocks
SELECT * FROM GOLD.ETHEREUM.FACT_BLOCKS
UNION ALL
SELECT * FROM GOLD.<CHAIN>.FACT_BLOCKS
LIMIT 1;

-- Traces
SELECT * FROM GOLD.ETHEREUM.FACT_TRACES
UNION ALL
SELECT * FROM GOLD.<CHAIN>.FACT_TRACES
LIMIT 1;
```

**If UNION fails:** Schema mismatch exists — fix before proceeding. The error message will identify the column mismatch.

---

## Phase 9: Functional Validation (Read-Only)

**No builds, no writes.** This phase queries existing production tables only.

### Step 9.1: Row Count Comparison

```sql
-- Compare nextgen vs legacy (if legacy exists)
SELECT 'legacy' as source, COUNT(*) as row_count
FROM PC_DBT_DB.PROD.FACT_<CHAIN>_TRANSACTIONS
WHERE block_timestamp >= CURRENT_DATE - 7

UNION ALL

SELECT 'nextgen' as source, COUNT(*) as row_count
FROM GOLD.<CHAIN>.FACT_TRANSACTIONS
WHERE block_date >= CURRENT_DATE - 7;
```

**Acceptable variance:** <5% (accounting for timing differences). Repeat for blocks, events, traces as needed.

### Step 9.2: Data Quality Spot Checks

```sql
-- Check for NULL addresses (should be rare)
SELECT COUNT(*) as null_from_count
FROM GOLD.<CHAIN>.FACT_TRANSACTIONS
WHERE from_address IS NULL
LIMIT 10;

-- Check block_date derivation
SELECT COUNT(*) as date_mismatch
FROM GOLD.<CHAIN>.FACT_TRANSACTIONS
WHERE block_date != block_timestamp::date
LIMIT 10;

-- Check address normalization
SELECT COUNT(*) as uppercase_count
FROM GOLD.<CHAIN>.FACT_TRANSACTIONS
WHERE from_address != LOWER(from_address)
LIMIT 10;
```

---

## Phase 10: GitHub Integration

### Step 10.1: Determine Git Context

```bash
CURRENT_BRANCH=$(git branch --show-current)
echo "Current branch: $CURRENT_BRANCH"
git status --short
```

### Step 10.2: Commit Validation Report

```bash
git add nextgen_dbt/documentation/migration_validation_reports/chains/<chain>_migration_report.md
git commit -m "docs: add <chain> migration validation report"
git push
```

### Step 10.3: PR Comment or Creation (Branch-Aware)

**If on a feature branch with existing PR:**
```bash
PR_NUMBER=$(gh pr list --head "$CURRENT_BRANCH" --json number --jq '.[0].number')
gh pr comment $PR_NUMBER --body "## Migration Validation: <CHAIN>
**Status:** PASS/FAIL/NEEDS REVIEW
Full report: nextgen_dbt/documentation/migration_validation_reports/chains/<chain>_migration_report.md"
```

**If on main:** Create a new branch and PR for the validation report.

---

## Output: Validation Report

### If report exists: UPDATE it

Read the existing report, clear stale findings (override columns, old `enabled` issues), and rewrite with current state. Keep the same file.

### If report doesn't exist: CREATE it

Include:
- Phase results table (all 10 phases)
- `additional_chain_metadata` assessment (what domains, why NULL if NULL)
- Silver layer status and justification
- Cross-chain comparison findings
- Legacy model data gap vs. derivation assessment — trace each model to its ultimate source, confirm no true data gaps, document nextgen placement
- Row count comparison results
- Protocol contracts validation results

**Save chain migration reports to:** `nextgen_dbt/documentation/migration_validation_reports/chains/<chain>_migration_report.md`

Do not write chain migration reports directly under `nextgen_dbt/documentation/migration_validation_reports/`; that root is reserved for shared indexes/logs and older reports that have not yet been reorganized.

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
