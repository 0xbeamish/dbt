# Add New Goldsky Chain to NextGen DBT

Systematically onboard a new Goldsky chain to the NextGen DBT medallion architecture.

## Initial Setup

**Before starting, confirm with user:**

1. **Chain name** (lowercase, no spaces): e.g., `plasma`, `hyperevm`, `abstract`
2. **Workflow mode**: Interactive (step-by-step approval) or Plan (generate full plan for review)
3. **Is this a brand new chain?** (no legacy tables exist)
4. **If new chain, which tables to add?**
   - [ ] Blocks
   - [ ] Transactions
   - [ ] Events
   - [ ] Traces

   *(Most chains need all four. Some chains like Abstract don't have traces.)*

---

## Phase 1: Snowflake Warehouse Setup

### Step 1.1: Confirm Warehouse Existence

Prompt the user to check if the following warehouses exist in Snowflake:

- `NEXTGEN_<CHAIN>_SMALL`
- `NEXTGEN_<CHAIN>_XL`

**Example check query:**
```sql
SHOW WAREHOUSES LIKE 'NEXTGEN_<CHAIN>%';
```

### Step 1.2: Create Warehouses (if needed)

If warehouses don't exist, provide the user with SQL to run:

```sql
-- Create SMALL warehouse (for incremental/test runs)
CREATE WAREHOUSE NEXTGEN_<CHAIN>_SMALL
  WITH WAREHOUSE_SIZE = 'SMALL'
  RESOURCE_CONSTRAINT = STANDARD_GEN_2
  AUTO_SUSPEND = 60;

-- Create XLARGE warehouse (for full refresh)
CREATE WAREHOUSE NEXTGEN_<CHAIN>_XL
  WITH WAREHOUSE_SIZE = 'XLARGE'
  RESOURCE_CONSTRAINT = STANDARD_GEN_2
  AUTO_SUSPEND = 60;
```

**⏸️ CHECKPOINT: Wait for user confirmation that warehouses are set up.**

---

## Phase 2: Chain Metadata Research

### Step 2.1: Gather Chain Information

Research the following fields for `chains_seed.csv`:

| Field | Description | Research Method |
|-------|-------------|-----------------|
| `chain` | Chain identifier (lowercase) | User provided |
| `vm_type` | Virtual machine type | Check legacy tables, chain docs |
| `chain_id_format` | Format of chain ID | Usually `eip155` for EVM |
| `chain_id_number` | Numeric chain ID | Chain docs, chainlist.org |
| `legacy_chain_agnostic_id` | CAIP-2 format | `eip155:<chain_id_number>` |
| `native_token_symbol` | Native token symbol | Chain docs, CoinGecko |
| `native_token_decimals` | Token decimals | Usually `18` for EVM |
| `chain_type` | `layer-1` or `layer-2` | Chain docs |
| `chain_category` | Category | Usually `smart-contracts` |
| `coingecko_id` | CoinGecko identifier | CoinGecko API/website |
| `wormhole_id` | Wormhole bridge ID | Wormhole docs (optional) |
| `gas_token_symbol` | Gas token symbol | Usually same as native token |
| `gas_token_decimals` | Gas token decimals | Usually `18` |
| `gas_token_coingecko_id` | Gas token CoinGecko ID | CoinGecko |
| `settlement_chain_id` | L1 settlement chain | For L2s only |
| `tech_stack` | Technology stack | Chain docs (e.g., `zk-stack`, `op-stack`) |
| `da_layer` | Data availability layer | Chain docs (e.g., `ethereum`) |
| `display_name` | Human-readable name | Chain docs |
| `block_explorer_url` | Block explorer URL | Chain docs |
| `is_stablecoin_supported` | Stablecoin support | Check with team |
| `is_bam_supported` | BAM support | Check with team |
| `is_expensive` | Processing cost flag | Usually `FALSE` |
| `is_testnet` | Testnet flag | Usually `FALSE` |
| `is_active` | Active flag | Usually `TRUE` |
| `added_by` | Your username | User provided |

### Step 2.2: Research Sources (with citations)

For each field, search in this priority order and **cite all sources with links**:

1. **Chain's official documentation** (highest priority)
2. **CoinGecko** - https://www.coingecko.com/
3. **DefiLlama** - https://defillama.com/
4. **Chainlist** - https://chainlist.org/
5. **Other sources** (specify)

**Output format:**
```
Field: value
Source: [Source Name](URL)
```

### Step 2.3: Check Legacy Tables for vm_type

Query Snowflake to check if legacy tables exist and what vm_type they use:

```sql
-- Check for legacy tables
SELECT table_name
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD'
  AND table_name LIKE 'FACT_<CHAIN>%'
ORDER BY table_name;
```

**⏸️ CHECKPOINT: Present researched metadata to user for verification before proceeding.**

---

## Phase 3: Update Chain Seed

### Step 3.1: Append to chains_seed.csv

After user verification, append the new row to:
`nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`

**Format:** Follow exact column order from existing rows.

---

## Phase 4: Legacy Table Analysis

**If this is a NEW CHAIN (no legacy tables):**
- Skip Steps 4.1-4.3
- Use the table list provided by user in Initial Setup
- Skip `compare_to_legacy` tests in Phase 5 (no legacy to compare against)
- Proceed directly to Phase 5

---

### Step 4.1: Identify Existing Legacy Tables

Query for all legacy tables:

```sql
SELECT table_name, row_count
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD'
  AND table_name LIKE 'FACT_<CHAIN>%'
ORDER BY table_name;
```

**Expected tables:**
- `fact_<chain>_blocks`
- `fact_<chain>_transactions`
- `fact_<chain>_events`
- `fact_<chain>_traces` (optional - some chains don't have traces)

### Step 4.2: Check for Missing Tables

If any expected tables are missing:

**⏸️ CHECKPOINT: Ask user to check with the team:**
- "The following legacy tables don't exist: [list]. Should we proceed without them, or does the team need to create them first?"

If proceeding without traces (like Abstract), note this for model generation.

### Step 4.3: Analyze Legacy Table Dependencies for Edge Cases

For each legacy table, analyze the SQL to find edge cases:

```bash
# Search legacy models for edge cases
grep -r "backfill\|missing_\|clean_goldsky" models/staging/<chain>/
```

**Edge cases to look for:**
- Backfill tables (e.g., `raw_hyperevm_backfill_logs_parquet`)
- Missing data tables (e.g., `missing_hyperevm_logs`)
- Clean macros (e.g., `clean_goldsky_hyperevm_logs`)
- Multiple source unions
- Special filtering or deduplication logic

**If edge cases found:**

**⏸️ CHECKPOINT: Present edge cases to user:**
```
Found the following edge cases in legacy tables:
1. [Edge case description] - [file path]
2. [Edge case description] - [file path]

These will need to be handled in the raw/bronze layers. Confirm to proceed.
```

---

## Phase 5: Build NextGen Models

### Step 5.1: Create Directory Structure

```
nextgen_dbt/models/chains/evm/<chain>/goldsky/
├── raw/
│   ├── raw_<chain>_blocks.sql
│   ├── raw_<chain>_transactions.sql
│   ├── raw_<chain>_events.sql
│   ├── raw_<chain>_traces.sql (if applicable)
│   └── <chain>_sources.yml
├── bronze/
│   ├── bronze_<chain>_blocks.sql
│   ├── bronze_<chain>_transactions.sql
│   ├── bronze_<chain>_events.sql
│   └── bronze_<chain>_traces.sql (if applicable)
├── silver/
│   ├── silver_<chain>_blocks.sql
│   ├── silver_<chain>_transactions.sql
│   ├── silver_<chain>_events.sql
│   └── silver_<chain>_traces.sql (if applicable)
├── gold/
│   ├── gold_<chain>_blocks.sql
│   ├── gold_<chain>_transactions.sql
│   ├── gold_<chain>_events.sql
│   └── gold_<chain>_traces.sql (if applicable)
└── schema.yml
```

### Step 5.2: Copy from Plasma Template

Use **Plasma** as the reference template for all models:
- `nextgen_dbt/models/chains/evm/plasma/goldsky/`

For each model type (blocks, transactions, events, traces):
1. Copy the Plasma model
2. Replace `plasma` with `<chain>` (case-sensitive)
3. Replace `PLASMA` with `<CHAIN>` (uppercase)
4. Update warehouse names: `NEXTGEN_<CHAIN>_SMALL`, `NEXTGEN_<CHAIN>_XL`

### Step 5.3: Handle Edge Cases

If edge cases were identified in Phase 4.3:

**For backfill/missing data (like HyperEVM):**
1. Add additional source tables to `<chain>_sources.yml`
2. Create `raw_<chain>_backfill_events.sql` and `bronze_<chain>_backfill_events.sql`
3. Union backfill data with main events in silver layer

**Reference:** See `hyperevm` implementation for backfill handling.

### Step 5.4: Handle No Traces

If chain has no traces (like Abstract):
1. Skip all `*_traces.sql` files
2. Update `schema.yml` to exclude traces

**Reference:** See `abstract` implementation.

### Step 5.5: Create Sources File

Create `<chain>_sources.yml`:

```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    tables:
      - name: raw_<chain>_transactions_parquet
        description: "Raw parquet source for <Chain> transactions (Goldsky)"
      - name: raw_<chain>_logs_parquet
        description: "Raw parquet source for <Chain> event logs (Goldsky)"
      - name: raw_<chain>_blocks_parquet
        description: "Raw parquet source for <Chain> blocks (Goldsky)"
      - name: raw_<chain>_traces_parquet  # if applicable
        description: "Raw parquet source for <Chain> traces (Goldsky)"
```

### Step 5.6: Create Consolidated Schema File

Create `schema.yml` at the goldsky level with:

1. **RAW layer tests:**
   - `dbt_utils.unique_combination_of_columns`
   - `not_null` on key columns

2. **BRONZE layer tests:**
   - `dbt_utils.equal_rowcount` (compare to raw)
   - `timestamp_range_match` (compare to raw)
   - `relationships` (FK to raw)

3. **SILVER layer tests:**
   - `dbt_utils.equal_rowcount` (compare to bronze)
   - `timestamp_range_match` (compare to bronze)
   - `relationships` (events/traces → bronze_transactions)

4. **GOLD layer tests:**
   - `dbt_utils.equal_rowcount` (compare to bronze/silver)
   - `compare_to_legacy` (if legacy tables exist - **skip for new chains**)

**Reference:** See `plasma/goldsky/schema.yml` for complete example.

**Note for new chains:** If no legacy tables exist, omit all `compare_to_legacy` test configurations from the schema.yml. Only pipeline tests (equal_rowcount, timestamp_range_match, relationships) will be used.

---

## Phase 6: Test Configuration Education

### Step 6.1: Pipeline Tests (Data Flow Validation)

**What they do:** Validate data flows correctly through RAW → BRONZE → SILVER → GOLD

**Tests included:**
- `equal_rowcount` - Row counts match between layers
- `timestamp_range_match` - Timestamp boundaries consistent
- `relationships` - Foreign keys exist in upstream tables

**How to run:**
```bash
# Run models AND pipeline tests automatically
cd ~/dbt/nextgen_dbt && source syncenv
dbt build -s models/chains/evm/<chain>/ --vars '{"test_mode": true}'
```

Pipeline tests run automatically with `dbt build`.

### Step 6.2: Legacy Comparison Tests

**What they do:** Compare Gold layer data against legacy `fact_*` tables in `PC_DBT_DB.PROD`

**Key parameters in schema.yml:**

| Parameter | Purpose | Example |
|-----------|---------|---------|
| `legacy_table` | Legacy table name | `fact_plasma_blocks` |
| `unique_key` | Join key(s) | `[block_number]` or `[transaction_hash, event_index]` |
| `include_columns` | Columns to compare | `[miner, block_hash, gas_used]` |
| `column_mappings` | Map new→legacy names (only if different) | `{miner: builder, block_hash: hash}` |
| `aggregate_columns` | Columns for daily SUM comparison | `[tx_count, gas_used]` |
| `numeric_columns` | Strict numeric comparison | `[gas_used, size]` |
| `timestamp_columns` | Exact timestamp comparison | `[block_timestamp]` |
| `join_override` | Custom join SQL (for complex keys) | See traces example |

**Example configuration:**
```yaml
tests:
  - compare_to_legacy:
      tags: ['legacy_comparison']
      config:
        enabled: "{{ var('run_legacy_comparison', false) }}"
      legacy_table: fact_<chain>_transactions
      unique_key: [transaction_hash]
      include_columns: [gas_used, input_data, from_address, to_address, block_timestamp]
      column_mappings:
        gas_used: receipt_gas_used
        input_data: input
      aggregate_columns: [gas_used]
      numeric_columns: [gas_used]
      timestamp_columns: [block_timestamp]
```

**How to run:**
```bash
# Legacy tests are DISABLED by default
# Must explicitly enable with --vars

# Run for specific model
dbt test -s gold_<chain>_blocks --vars '{"run_legacy_comparison": true}'

# Run all legacy tests for chain
dbt test -s tag:legacy_comparison --select models/chains/evm/<chain>/ --vars '{"run_legacy_comparison": true}'

# Run with custom lookback (default: 3 days)
dbt test -s gold_<chain>_blocks --vars '{"run_legacy_comparison": true, "lookback_days": 7}'

# Full table scan (no lookback limit)
dbt test -s gold_<chain>_blocks --vars '{"run_legacy_comparison": true, "lookback_days": 0}'
```

**Note:** Legacy tests are NOT triggered by `dbt build` - they must be run explicitly.

**Full documentation:** See `nextgen_dbt/documentation/overview/MACROS.md` Section 7.

---

## Phase 7: Verification

### Step 7.1: Compile Check

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt compile -s models/chains/evm/<chain>/
```

Verify no compilation errors.

### Step 7.2: Test Build (1-day window)

```bash
dbt build -s models/chains/evm/<chain>/ --vars '{"test_mode": true}'
```

This runs:
- All models (RAW → BRONZE → SILVER → GOLD)
- All pipeline tests (equal_rowcount, timestamp_range_match, relationships)

### Step 7.3: Legacy Comparison (if applicable)

**Skip this step for new chains with no legacy tables.**

```bash
# Run legacy comparison for each Gold model
dbt test -s gold_<chain>_blocks --vars '{"run_legacy_comparison": true}'
dbt test -s gold_<chain>_transactions --vars '{"run_legacy_comparison": true}'
dbt test -s gold_<chain>_events --vars '{"run_legacy_comparison": true}'
dbt test -s gold_<chain>_traces --vars '{"run_legacy_comparison": true}'  # if applicable
```

---

## Phase 8: Completion Checklist

### Files Created

- [ ] `nextgen_dbt/models/chains/evm/<chain>/goldsky/raw/raw_<chain>_blocks.sql`
- [ ] `nextgen_dbt/models/chains/evm/<chain>/goldsky/raw/raw_<chain>_transactions.sql`
- [ ] `nextgen_dbt/models/chains/evm/<chain>/goldsky/raw/raw_<chain>_events.sql`
- [ ] `nextgen_dbt/models/chains/evm/<chain>/goldsky/raw/raw_<chain>_traces.sql` (if applicable)
- [ ] `nextgen_dbt/models/chains/evm/<chain>/goldsky/raw/<chain>_sources.yml`
- [ ] `nextgen_dbt/models/chains/evm/<chain>/goldsky/bronze/bronze_<chain>_*.sql`
- [ ] `nextgen_dbt/models/chains/evm/<chain>/goldsky/silver/silver_<chain>_*.sql`
- [ ] `nextgen_dbt/models/chains/evm/<chain>/goldsky/gold/gold_<chain>_*.sql`
- [ ] `nextgen_dbt/models/chains/evm/<chain>/goldsky/schema.yml`

### Files Modified

- [ ] `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`

### Manual Steps Required

- [ ] **Snowflake warehouses created** (if they didn't exist)
- [ ] **dbt_project.yml updated** (managed separately - remind user to update if needed)
- [ ] **Dagster jobs configured** (separate repository - remind user)

### Verification Completed

- [ ] `dbt compile` passes with no errors
- [ ] `dbt build --vars '{"test_mode": true}'` passes
- [ ] Legacy comparison tests pass (if applicable)

---

## Quick Reference Commands

```bash
# Setup environment
cd ~/dbt/nextgen_dbt && source syncenv

# Compile only (syntax check)
dbt compile -s models/chains/evm/<chain>/

# Build with test mode (1-day window) + pipeline tests
dbt build -s models/chains/evm/<chain>/ --vars '{"test_mode": true}'

# Run legacy comparison tests (explicit)
dbt test -s tag:legacy_comparison --select models/chains/evm/<chain>/ --vars '{"run_legacy_comparison": true}'

# Full refresh (all data)
dbt run -s models/chains/evm/<chain>/ --full-refresh

# List models in chain
dbt ls -s models/chains/evm/<chain>/ --resource-type model
```

---

## Example Invocation

```
/add-goldsky-chain

Chain name: mychain
Mode: interactive
```

The agent will then guide you through each phase with checkpoints for approval.
