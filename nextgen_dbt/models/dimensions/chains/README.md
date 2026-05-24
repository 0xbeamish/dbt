# Dim Chains Flow

## Overview

Type 2 Slowly Changing Dimension (SCD) for chain metadata. Tracks historical changes to chain information including chain_id_format, chain_id_reference, and native token details.

**Key Design Decisions:**
- **`legacy_chain_agnostic_id`** controlled directly in seed file (e.g., "eip155:1") - not computed
- **Construct `native_token_contract_address`** in dbt model: `{legacy_chain_agnostic_id}:native` (e.g., "eip155:1:native")
- Type 2 SCD tracks historical changes with `effective_start_ts` and `effective_end_ts`

---

## Layer Responsibilities

### Raw
- Lightweight view over seed CSV file
- No transformations; just expose columns for bronze to consume

### Bronze
- Apply column normalization (lowercase chain/vm_type, type casts)
- Incremental table keyed on `(chain, vm_type, observed_at)` to preserve every upstream snapshot
- No SCD2 logic here—bronze just captures raw changes
- Adds `change_ts` (same as `observed_at` for seed source)

### Silver
- Type-2 SCD model (`silver_chains_metadata`)
- **⚠️ Protected from full refresh**: Uses `full_refresh=var("allow_full_refresh_chains", false)` in config to prevent accidental full refresh that would lose all SCD2 historical data
- **Change Detection Logic:**
  1. Compute `attribute_hash` of all attribute columns
  2. Use `LAG()` window function to compare with previous version's hash
  3. Filter to only rows where `attribute_hash <> previous_hash` (actual changes)
  4. Use `LEAD()` window function to determine `next_change_ts` for each version
- **SCD2 Effective Dates:**
  - `effective_start_ts` = `change_ts` (when this version became effective)
  - `effective_end_ts` = `next_change_ts - 0.001 seconds` (or `9999-12-31` if current)
  - `is_current` = `true` when `next_change_ts IS NULL` (no future version exists)
- Compute `change_id` (unique per change) and `chain_sk` (surrogate key per version)
- Construct `native_token_contract_address` from `legacy_chain_agnostic_id`
- Compute `artemis_chain_id` (immutable, constant across all versions)
- **Incremental Strategy**: Merges new `change_id`s only, preserving all historical versions

### Gold
- `dim_chains` consolidates all sources (currently just seed, structured for future manual/API sources)
- **⚠️ Protected from full refresh**: Uses `full_refresh=var("allow_full_refresh_chains", false)` in config to prevent accidental full refresh that would lose all SCD2 historical data
- **Incremental Strategy**: 
  - Materialized as incremental with `unique_key='change_id'`
  - Reads all of silver each run; merge upserts by `change_id` so SCD2 closure rows (same change_id, updated `effective_end_ts` / `is_current`) propagate correctly
  - Merges new changes while preserving all existing historical versions
- **Deduplication**: Uses `QUALIFY ROW_NUMBER()` to handle multiple sources (future: manual/API sources)
- Provides current view via `is_current` flag or `effective_end_ts = '9999-12-31'`
- **Never full refresh** - this would lose all SCD2 historical data (protected by config)

---

## Schema

### Seed File (`chains_seed.csv`)

| Column | Type | Description | Example |
|--------|------|-------------|---------|
| `chain` | VARCHAR | Chain identifier | `ethereum` |
| `vm_type` | VARCHAR | VM type identifier | `evm` |
| `chain_id_format` | VARCHAR | Chain ID format prefix | `eip155` |
| `chain_id_reference` | VARCHAR | CAIP-2 reference (numeric string for EVM, e.g. `1`, `8453`; string ID for Cosmos, e.g. `pio-mainnet-1`) | `1` |
| `legacy_chain_agnostic_id` | VARCHAR | Legacy chain agnostic ID | `eip155:1` |
| `native_token_symbol` | VARCHAR | Native token symbol | `ETH` |
| `native_token_decimals` | INTEGER | Native token decimals | `18` |
| `chain_type` | VARCHAR | Chain type classification | `layer-1` |
| `chain_category` | VARCHAR | Chain category | `smart-contracts` |
| `coingecko_id` | VARCHAR | CoinGecko ID for pricing | `ethereum` |
| `wormhole_id` | INTEGER | Wormhole bridge ID | `2` |
| `is_stablecoin_supported` | BOOLEAN | Whether stablecoin pipeline is supported | `TRUE` |
| `is_bam_supported` | BOOLEAN | Whether BAM is supported | `TRUE` |
| `is_expensive` | BOOLEAN | Whether chain has expensive costs | `FALSE` |
| `is_testnet` | BOOLEAN | Whether this is a testnet | `FALSE` |
| `is_active` | BOOLEAN | Whether chain is marked active in the seed. Currently metadata only; Phase 2 will make it part of the SCD2 retire predicate. | `TRUE` |
| `added_by` | VARCHAR | User/system that added the chain | `chrisrogers` |

### Gold Dimension (`dim_chains`)

**Computed Columns:**
- `artemis_chain_id`: **Immutable Artemis chain identifier** (deterministic hash of `chain` + `vm_type`). This ID remains constant across all SCD2 versions for the same chain. **Use this as PK/FK in fact tables** instead of `chain`/`vm_type` strings.
- `legacy_chain_agnostic_id`: Legacy chain agnostic ID (e.g., "eip155:1") - controlled directly in seed file
- `native_token_contract_address`: Constructed as `{legacy_chain_agnostic_id}:native` (e.g., "eip155:1:native")
- `chain_sk`: Surrogate key for specific dimension row version (unique per SCD2 version)
- `is_current`: Boolean flag (true when `effective_end_ts = '9999-12-31'`)

**SCD2 Columns:**
- `effective_start_ts`: When this version became effective (from `change_ts` in silver)
- `effective_end_ts`: When this version stopped being effective (9999-12-31 for current, or `next_change_ts - 0.001 seconds` for historical)
- `change_id`: Unique identifier for this specific change (used as `unique_key` for incremental merge)
- `attribute_hash`: Hash of all attribute columns for change detection (computed in silver layer)

**All Attribute Columns:**
- `chain`, `vm_type`, `chain_id_format`, `chain_id_reference`, `legacy_chain_agnostic_id`
- `native_token_symbol`, `native_token_decimals`, `native_token_contract_address`
- `chain_type`, `chain_category`, `coingecko_id`, `wormhole_id`
- `is_stablecoin_supported`, `is_bam_supported`, `is_expensive`, `is_testnet`, `is_active`
- `added_by`

**Metadata Columns:**
- `source_system`: Source identifier (e.g., 'seed')
- `source_rank`: Source priority (1 for seed, higher for manual/API sources)
- `ingested_at`: Timestamp when record was ingested

---

## Usage Examples

### Get Current Chain Metadata

```sql
SELECT 
    chain,
    vm_type,
    artemis_chain_id,
    legacy_chain_agnostic_id,
    native_token_contract_address,
    native_token_symbol,
    native_token_decimals
FROM {{ ref("gold_chains_metadata") }}
WHERE is_current = true
```

### Join to Transfers Table

```sql
SELECT 
    t.*,
    c.native_token_contract_address,
    c.native_token_symbol
FROM {{ ref("fact_evm_native_transfers") }} t
INNER JOIN {{ ref("gold_chains_metadata") }} c
    ON t.artemis_chain_id = c.artemis_chain_id  -- Use immutable ID for joins
    AND c.is_current = true
```

**Note:** Fact tables should store `artemis_chain_id` as a foreign key. This ensures referential integrity and allows joins without string matching on `chain`/`vm_type`.

### Get Historical Chain Metadata

```sql
SELECT 
    chain,
    artemis_chain_id,
    legacy_chain_agnostic_id,
    native_token_contract_address,
    effective_start_ts,
    effective_end_ts,
    is_current
FROM {{ ref("gold_chains_metadata") }}
WHERE chain = 'ethereum'
ORDER BY effective_start_ts DESC
```

### Time-Travel Query (Historical State)

```sql
-- Get chain metadata as it existed on a specific date
SELECT 
    chain,
    artemis_chain_id,
    coingecko_id,
    native_token_symbol
FROM {{ ref("gold_chains_metadata") }}
WHERE chain = 'ethereum'
    AND '2024-03-15'::timestamp_ntz >= effective_start_ts
    AND '2024-03-15'::timestamp_ntz < effective_end_ts
```

### Query All Versions of a Chain

```sql
-- See complete change history for a chain
SELECT 
    chain,
    artemis_chain_id,  -- Same across all versions
    coingecko_id,
    effective_start_ts,
    effective_end_ts,
    is_current,
    change_id,
    attribute_hash
FROM {{ ref("gold_chains_metadata") }}
WHERE artemis_chain_id = 'abc123'  -- Use immutable ID
ORDER BY effective_start_ts ASC
```

---

## Type 2 SCD Behavior

### How SCD2 Works

**Target State Behavior:**

The dimension table maintains a complete historical record of all changes to chain metadata. Each time any attribute changes, a new version is created while preserving all previous versions.

**Key Concepts:**

1. **Immutable `artemis_chain_id`**: 
   - Generated once from `chain` + `vm_type` using deterministic hash
   - Remains **constant** across all SCD2 versions for the same chain
   - Used as PK/FK in fact tables for joins (not `chain`/`vm_type` strings)

2. **Change Detection**:
   - Silver layer computes `attribute_hash` (MD5 of all attribute columns)
   - Compares with previous version's hash using `LAG()` window function
   - Only creates new version when `attribute_hash <> previous_hash` (actual change detected)

3. **Effective Date Management**:
   - `effective_start_ts`: When this version became effective (from `change_ts`)
   - `effective_end_ts`: When this version stopped being effective
     - Current version: `9999-12-31` (never expires)
     - Historical version: `next_change_ts - 0.001 seconds` (closes when next version starts)
   - `is_current`: Boolean flag (`true` when `effective_end_ts = '9999-12-31'`)
   - `is_active`: Seed-carried status flag. Until the Phase 2 retire-flag flow lands, this is metadata only and does not by itself remove a row from the current chain assignment surface.

4. **Version Lifecycle**:
   - When attributes change, silver layer creates new row with new `change_id`
   - Previous row's `effective_end_ts` is updated from `9999-12-31` to `new_effective_start_ts - 0.001 seconds`
   - New row becomes current version with `effective_end_ts = '9999-12-31'`

**Example Timeline:**

```
Initial State (2024-01-01):
┌─────────────┬──────────────┬─────────────────────┬─────────────────────┬────────────┐
│ artemis_id  │ coingecko_id │ effective_start_ts  │ effective_end_ts    │ is_current │
├─────────────┼──────────────┼─────────────────────┼─────────────────────┼────────────┤
│ abc123      │ ethereum     │ 2024-01-01 00:00:00 │ 9999-12-31 00:00:00 │ true       │
└─────────────┴──────────────┴─────────────────────┴─────────────────────┴────────────┘

After Change (2024-06-01 - coingecko_id updated to 'ethereum-v2'):
┌─────────────┬──────────────┬─────────────────────┬─────────────────────┬────────────┐
│ artemis_id  │ coingecko_id │ effective_start_ts  │ effective_end_ts    │ is_current │
├─────────────┼──────────────┼─────────────────────┼─────────────────────┼────────────┤
│ abc123      │ ethereum     │ 2024-01-01 00:00:00 │ 2024-05-31 23:59:59 │ false      │ ← Historical
│ abc123      │ ethereum-v2  │ 2024-06-01 00:00:00 │ 9999-12-31 00:00:00 │ true       │ ← Current
└─────────────┴──────────────┴─────────────────────┴─────────────────────┴────────────┘
```

**Important Behaviors:**

- ✅ **Never full refresh SCD2 tables** (silver/gold) - this would **lose all historical data**
- ✅ **Full refresh upstream only** (raw/bronze) if needed for data quality issues
- ✅ **Incremental merge** on `change_id` ensures new changes are added without losing history
- ✅ **Attribute hash** detects actual changes (not just timestamp changes - if attributes are the same, no new version is created)
- ✅ **Time-travel queries**: Can query historical state by filtering on `effective_start_ts` and `effective_end_ts`
- ✅ **Referential integrity**: `artemis_chain_id` remains constant, so fact table joins always work regardless of which version is current

---

## Workflow

### Standard Update Process

1. Update `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`
2. Run `dbt seed --select chains_seed` (if seed changed)
3. Run `dbt run --select +dim_chains` (the `+` ensures all upstream dependencies are built: raw → bronze → silver → gold)
4. Run `dbt test --select +dim_chains` (validates data quality across all layers)

**Incremental updates (normal workflow):**
```bash
cd nextgen_dbt
source ../venv/bin/activate
DBT_PROFILES_DIR=.. dbt seed --select chains_seed
DBT_PROFILES_DIR=.. dbt run --select dim_chains+  # NO --full-refresh
DBT_PROFILES_DIR=.. dbt test --select dim_chains+
```

**Initial setup (first time only):**
```bash
DBT_PROFILES_DIR=.. dbt seed --select chains_seed
DBT_PROFILES_DIR=.. dbt run --select dim_chains+  # First run builds everything
DBT_PROFILES_DIR=.. dbt test --select dim_chains+
```

### When to Full Refresh

**⚠️ IMPORTANT: Do NOT full refresh SCD2 tables (silver/gold)**

**SCD2 tables are protected from full refresh:**
- `silver_chains_metadata` and `dim_chains` use `full_refresh=var("allow_full_refresh_chains", false)` in config
- This prevents accidental full refresh that would **lose all SCD2 historical data**
- To allow full refresh, explicitly set: `--vars '{"allow_full_refresh_chains": true}'`

**Only full refresh upstream layers if:**
- Data quality issues in raw/bronze layers
- Schema changes in seed file that require reprocessing
- Need to rebuild from scratch (first time setup)

**Full refresh upstream only:**
```bash
# Only refresh raw/bronze, NOT silver/gold
DBT_PROFILES_DIR=.. dbt run --full-refresh --select raw_chains_metadata bronze_chains_metadata
DBT_PROFILES_DIR=.. dbt run --select silver_chains_metadata dim_chains  # Incremental merge preserves history
```

**To exclude protected SCD2 tables from full refresh (recommended for testing):**
```bash
# Full refresh core.* but exclude protected SCD2 tables
dbt run --select "core.*+" --exclude "tag:protect_from_full_refresh" --full-refresh
```

**Why this matters:**
- Full refreshing silver/gold would **lose all SCD2 historical data**
- Incremental merge on `change_id` correctly adds new changes while preserving history
- Silver layer's change detection logic ensures only actual attribute changes create new versions
- Protection ensures historical data is never accidentally lost during testing or full refresh operations

---

## Key Principles

1. **Separation of Concerns**: Chain ID components (`chain_id_format`, `chain_id_reference`) stored separately in seed; combined in dbt models
2. **Single Source of Truth**: All chain metadata flows through dimension table
3. **Historical Tracking**: Type 2 SCD preserves all changes for audit and analysis
4. **Extensibility**: Structure supports future sources (manual updates, API feeds) via silver layer pattern

---

## Implementation Validation

### ✅ Alignment Check

**Seed File → Implementation:**
- ✅ All seed columns documented and implemented
- ✅ `legacy_chain_agnostic_id` controlled in seed (not computed)
- ✅ `native_token_contract_address` constructed in silver layer

**SCD2 Logic:**
- ✅ Change detection via `attribute_hash` comparison (silver layer)
- ✅ Effective dates computed via window functions (`LAG`/`LEAD`)
- ✅ `artemis_chain_id` computed once and remains immutable
- ✅ Incremental merge on `change_id` preserves history

**Incremental Strategy:**
- ✅ Silver: Filters to `observed_at > max(ingested_at)` (new snapshots only)
- ✅ Gold: Reads all of silver each run; merge by `change_id` upserts both new rows and SCD2 closure updates (same change_id, refreshed `effective_end_ts`/`is_current`)
- ✅ Both use `merge` strategy to update existing rows and insert new ones

**Full Refresh Policy:**
- ✅ Documentation clarifies: **Never full refresh SCD2 tables** (silver/gold)
- ✅ Only full refresh upstream (raw/bronze) if needed for data quality

---

## Future Enhancements

- **Multiple Sources**: Add `silver_chains_manual` for manual updates (higher source_rank than seed)
- **Additional Metadata**: Add columns for null addresses, system addresses, etc. as needed
- **Chain Status Tracking**: Enhance `is_active` with status history (maintenance, deprecated, etc.)
- **API Sources**: Add automated chain metadata updates from external APIs
