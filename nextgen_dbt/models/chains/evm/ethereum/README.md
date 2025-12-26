# Ethereum NextGen Data Pipeline

**Status:** Phase 1 - Core Unification Layer  
**Current Source:** Flipside  
**VM Type:** EVM  
**Database/Schema Organization:** RAW.ETHEREUM → BRONZE.ETHEREUM → SILVER.ETHEREUM → GOLD.ETHEREUM → GOLD.UNIFIED

---

## Overview

This is the reference implementation of the NextGen Unification Layer for EVM chains. The Ethereum flow establishes the reusable pattern for all EVM chains (Base, Arbitrum, Optimism, Polygon, etc.).

**Key Principles:**
- ✅ **Complete isolation** from legacy project (no cross-project refs)
- ✅ **Address normalization** in Bronze (lowercase all addresses)
- ✅ **Row hashing** for incremental efficiency (Bronze + selective Silver)
- ✅ **Clean layering** with distinct responsibilities at each tier
- ✅ **Schema consistency** enabling cross-chain stacking in GOLD.UNIFIED
- ✅ **Multi-source support** - organized by source provider for future extensibility

---

## Architecture

### Folder Structure

```
chains/evm/ethereum/
├── flipside/              # Flipside-specific source processing
│   ├── raw/               # RAW.ETHEREUM - Pass-through views
│   ├── bronze/            # BRONZE.ETHEREUM - Provider-specific normalization
│   ├── silver/            # SILVER.ETHEREUM - Standardized tables (current)
│   └── gold/              # GOLD.ETHEREUM - Production-ready tables (current)
├── dune/                  # Dune-specific source processing (future)
│   ├── raw/               # Future: Dune source views
│   └── bronze/            # Future: Dune-specific normalization
├── ancillary/             # Ethereum-specific dimension tables
│   ├── dim_ethereum_builder_tags.sql
│   └── dim_ethereum_contract_addresses.sql
├── silver/                # Future: Unified silver (combines all sources)
└── gold/                  # Future: Unified gold (combines all sources)
```

**Current State:** Silver and Gold are within `flipside/` since only one source exists.  
**Future State:** When multiple sources are added, Silver and Gold will move to `ethereum/` level to unify all sources.

---

## Layer Architecture

### RAW Layer (`RAW.ETHEREUM`)
**Location:** `flipside/raw/`  
**Purpose:** Expose source systems with minimal transformation

**Models (5 incremental tables):**
- `raw_ethereum_events` - Pass-through to Flipside fact_event_logs
- `raw_ethereum_transactions` - Pass-through to Flipside fact_transactions
- `raw_ethereum_traces` - Pass-through to Flipside fact_traces
- `raw_ethereum_blocks` - Pass-through to Flipside fact_blocks
- `raw_ethereum_genesis_transactions` - Parquet unpack for genesis native transfers (July 30, 2015)

**Key Features:**
- Explicitly lists all columns (prevents schema drift)
- Explicit type casting to enforce schema contract
- Incremental filtering: 5-day lookback via `date_based_incremental_filter` macro
- Test mode support: `test_mode_filter` macro limits to last 14 days when `test_mode=true`
  - Default: Last 14 days (no vars needed)
  - Override: Custom dates via `--vars '{"test_mode": true, "test_start_date": "2024-01-01", "test_end_date": "2024-01-02"}'`
- Genesis transactions unpacked from parquet (uses LIMIT in test mode)

---

### BRONZE Layer (`BRONZE.ETHEREUM`)
**Location:** `flipside/bronze/`  
**Purpose:** Provider-specific normalization + address optimization + row hashing

**Models (5 incremental tables):**
1. `bronze_ethereum_events` - Normalizes event logs, joins to transactions for success status
2. `bronze_ethereum_transactions` - Normalized transactions
3. `bronze_ethereum_traces` - Normalized traces
4. `bronze_ethereum_blocks` - Normalized blocks
5. `bronze_ethereum_genesis_transactions` - Genesis native ETH transfers with address normalization

**Optimizations Applied:**
- ✅ **Address normalization**: All address columns lowercased (`contract_address`, `from_address`, `to_address`, `miner`)
- ✅ **Row hashing**: MD5 hash of content columns for efficient change detection (`source_row_hash`)
- ✅ **Chain metadata**: Sources `artemis_chain_id` and `vm_type` from `dim_chains` dimension table (replaces hardcoded values)
- ✅ **Metadata**: Added `source_system='flipside'`, `ingested_at` timestamp
- ✅ **Incremental strategy**: Separated filters - date-based incremental filter on source (3-day lookback, works with timestamp columns), hash filter for change detection

**Design Decision:**
- **Inline SQL approach** (no chain-branching macros) for readability and easy copy-paste to other chains
- **Source-specific**: Each provider has its own bronze layer for provider-specific normalization
- **Chain metadata from dimension table**: Sources `artemis_chain_id` and `vm_type` from `dim_chains` (replaces hardcoded values)
- **Dependency**: Requires `dim_chains` to be built first (`dbt seed --select chains_seed && dbt run --select +dim_chains`)

---

### SILVER Layer (`SILVER.ETHEREUM`)
**Location:** `flipside/silver/` (current), `ethereum/silver/` (future when multiple sources)  
**Purpose:** VM-agnostic standardized fact tables

**Models (4 incremental tables):**
1. `silver_ethereum_events` - Standardized events with transaction enrichment (`tx_from_address`, `tx_to_address`)
2. `silver_ethereum_transactions` - Standardized transactions (includes genesis + regular)
3. `silver_ethereum_blocks` - Standardized blocks (no builder enrichment)
4. `silver_ethereum_traces` - Standardized traces

**Current Implementation:**
- Unifies regular transactions + genesis transactions via UNION ALL
- Carries forward `artemis_chain_id` and `vm_type` from Bronze (sourced from `dim_chains`)
- Events enriched with `tx_from_address` and `tx_to_address` from transactions table (for USDT Issue/Redeem standardization)
- Recomputes `source_row_hash` to include new enrichment fields
- Preserves `bronze_source_row_hash` for data lineage
- Carries forward `source_system` and `source_row_hash` from Bronze
- Incremental filtering: Separated date-based incremental filter (3-day lookback, works with timestamp columns) and hash filter (change detection)

**Future Multi-Source Pattern:**
When Dune (or other sources) are added, Silver will move to `ethereum/silver/` and unify all sources:
```sql
-- Future: ethereum/silver/silver_ethereum_transactions.sql
with flipside_txns as (
    select * from {{ ref("bronze_ethereum_transactions") }}  -- from flipside/bronze/
    where source_system = 'flipside'
),
dune_txns as (
    select * from {{ ref("bronze_ethereum_transactions") }}  -- from dune/bronze/
    where source_system = 'dune'
),
unified_txns as (
    select * from flipside_txns
    union all
    select * from dune_txns
    -- Deduplication: prefer flipside over dune for same transaction_hash
    qualify row_number() over (
        partition by transaction_hash 
        order by case source_system when 'flipside' then 1 else 2 end
    ) = 1
)
select
    *,
    'ethereum' as chain,
    'eip155:1' as chain_id
from unified_txns
```

**Note:** Operations like decoded events, token transfers, native transfers, transfers, address credits/debits/balances are built on unified tables in `chains/evm/all/` and `chains/unified/`.

---

### GOLD Layer (`GOLD.ETHEREUM`)
**Location:** `flipside/gold/` (current), `ethereum/gold/` (future when multiple sources)  
**Purpose:** Production-grade standardized tables with final schema validation

**Models (4 incremental tables):**
1. `gold_ethereum_events`
2. `gold_ethereum_transactions`
3. `gold_ethereum_blocks`
4. `gold_ethereum_traces`

**Characteristics:**
- Thin selects from Silver (no additional logic)
- 100% schema consistency (enables GOLD.UNIFIED stacking)
- Clustering on `block_date` for production query performance
- Incremental filtering: Separated date-based incremental filter (3-day lookback, works with timestamp columns), hash filter (change detection), and test mode filter
- Final validation tests
- Ready for cross-chain union

**Note:** No builder enrichment in core Gold tables (moved to OUTPUT layer)

---

### UNIFIED Layer (`GOLD.UNIFIED`)
**Location:** `chains/evm/all/` and `chains/unified/`  
**Purpose:** Cross-chain and cross-VM union tables

**VM-Specific Unified (`chains/evm/all/`):**
- `fact_evm_events` - UNION ALL of all EVM chain gold tables, carries forward `vm_type` from gold tables
- `fact_evm_transactions` - UNION ALL of all EVM chain gold tables, carries forward `vm_type` from gold tables
- `fact_evm_blocks` - UNION ALL of all EVM chain gold tables, carries forward `vm_type` from gold tables
- `fact_evm_traces` - UNION ALL of all EVM chain gold tables, carries forward `vm_type` from gold tables

**Key Features:**
- Chain-aware incremental loading: New chains get full load, existing chains get 3-day incremental
- Clustering on `["artemis_chain_id", "block_date"]` for query optimization
- Uses `chain_aware_incremental_filter` macro for seamless new chain onboarding

**Cross-VM Unified (`chains/unified/`):**
- `fact_events` - UNION ALL of all VM types (no VM prefix)
- `fact_transactions` - UNION ALL of all VM types (no VM prefix)
- `fact_blocks` - UNION ALL of all VM types (no VM prefix)
- `fact_traces` - UNION ALL of all VM types (no VM prefix)

**Phase 1:** Ethereum only  
**Phase 2+:** Will expand to Base, Arbitrum, Optimism, etc. with simple UNION ALL additions

---

## Developer Optimizations Implemented

### 1. Address Normalization (BRONZE)
All address columns converted to lowercase in Bronze layer:
```sql
lower(contract_address) as contract_address,
lower(from_address) as from_address,
lower(to_address) as to_address,
lower(miner) as miner
```

**Benefits:**
- 3-5x faster joins (direct equality vs. function calls)
- Eliminates expensive `LOWER()` in downstream SQL
- Enables index usage

### 2. Row Hashing (BRONZE + SILVER)
MD5 hash of mutable content columns for efficient change detection:

**Hash Composition:**
- **Excludes**: Primary keys (unique identifiers), immutable blockchain data, metadata columns, computed fields
- **Includes**: Only mutable/correctable content fields that could be updated by upstream providers
- **Purpose**: Detect when upstream data corrections occur for existing records

**Change Detection Logic:**
Separated filters for clarity and correctness:
```sql
-- Performance filter (on source data)
with raw_data as (
    select * from {{ ref("upstream") }}
    where {{ date_based_incremental_filter(date_column='block_date', lookback_days=3) }}
)

-- Change detection filter (on output)
where {{ hash_based_incremental_filter(unique_key_columns, hash_column='source_row_hash') }}
```

**Macros Used:**
- `date_based_incremental_filter`: Performance optimization (limits source data to last N days)
- `hash_based_incremental_filter`: Pure change detection (checks if `(unique_key, hash)` exists in target)
- `test_mode_filter`: Test mode support (limits to last 14 days when `test_mode=true`)

**How It Works:**
1. **New Records**: Primary key doesn't exist → row is inserted
2. **Changed Records**: Primary key exists but `source_row_hash` differs → row is updated via merge
3. **Unchanged Records**: Primary key + `source_row_hash` match → row is skipped

**Example:**
- Block 18,000,000's `gas_used` is corrected upstream
- `block_number` (primary key) stays the same: `18000000`
- `source_row_hash` changes (because `gas_used` is in the hash)
- Filter detects: `(18000000, new_hash) NOT IN target` → processes update
- Merge strategy updates the existing row with corrected data

**Timestamp Tracking:**
- **`ingested_at`**: Set on first insert, **never changes** even if row is updated (preserves original ingestion time)
- **`updated_at`**: Set on every write (insert or update), tracks when row was last modified
- **Merge Strategy**: Uses `merge_exclude_columns` to preserve `ingested_at` while updating `updated_at`

**Benefits:**
- 60-70% reduction in incremental run times
- Skip unchanged rows early in pipeline
- 2-4x faster merges
- Automatic detection of upstream data corrections
- Preserves data lineage via `ingested_at` timestamp

**Silver strategy:**
- Events table recomputes hash to include `tx_from_address` and `tx_to_address` enrichment
- Preserves `bronze_source_row_hash` for data lineage
- Other Silver tables carry forward Bronze hash unchanged

---

## File Structure

### Current Implementation (Flipside Only)

```
chains/evm/ethereum/
├── flipside/
│   ├── raw/ (6 files) → RAW.ETHEREUM
│   │   ├── ethereum_sources.yml
│   │   ├── raw_ethereum_events.sql
│   │   ├── raw_ethereum_transactions.sql
│   │   ├── raw_ethereum_traces.sql
│   │   ├── raw_ethereum_blocks.sql
│   │   ├── raw_ethereum_genesis_transactions.sql
│   │   └── schema.yml
│   │
│   ├── bronze/ (6 files) → BRONZE.ETHEREUM
│   │   ├── bronze_ethereum_events.sql
│   │   ├── bronze_ethereum_transactions.sql
│   │   ├── bronze_ethereum_traces.sql
│   │   ├── bronze_ethereum_blocks.sql
│   │   ├── bronze_ethereum_genesis_transactions.sql
│   │   └── schema.yml
│   │
│   ├── silver/ (5 files) → SILVER.ETHEREUM
│   │   ├── silver_ethereum_events.sql
│   │   ├── silver_ethereum_transactions.sql
│   │   ├── silver_ethereum_blocks.sql
│   │   ├── silver_ethereum_traces.sql
│   │   └── schema.yml
│   │
│   └── gold/ (5 files) → GOLD.ETHEREUM
│       ├── gold_ethereum_events.sql
│       ├── gold_ethereum_transactions.sql
│       ├── gold_ethereum_blocks.sql
│       ├── gold_ethereum_traces.sql
│       └── schema.yml
│
├── ancillary/ (2 files)
│   ├── dim_ethereum_builder_tags.sql
│   └── dim_ethereum_contract_addresses.sql
│
├── dune/
│   └── PLACEHOLDER.md (future source)
│
└── agents/
    └── (evaluation documents)
```

**Total:** 22 models + 3 schema files + 2 ancillary models = 27 files

---

## Workflow Commands

### Full Refresh (First Run)
```bash
# IMPORTANT: Build chains dimension first (bronze layer depends on it)
dbt seed --select chains_seed
dbt run --select +dim_chains --full-refresh

# RAW layer (incremental tables, 5-day lookback)
dbt run --select path:models/chains/evm/ethereum/flipside/raw --full-refresh

# BRONZE layer (build from scratch)
dbt run --select path:models/chains/evm/ethereum/flipside/bronze --full-refresh

# SILVER layer (build from scratch)
dbt run --select path:models/chains/evm/ethereum/flipside/silver --full-refresh

# GOLD layer (build from scratch)
dbt run --select path:models/chains/evm/ethereum/flipside/gold --full-refresh

# UNIFIED layer (incremental tables)
dbt run --select path:models/chains/evm/all --full-refresh
dbt run --select path:models/chains/unified --full-refresh
```

### Incremental Runs (Daily)
```bash
# All Ethereum layers
dbt run --select path:models/chains/evm/ethereum+

# Or specific layer
dbt run --select path:models/chains/evm/ethereum/flipside/silver
```

### Run Tests
```bash
# All Ethereum tests
dbt test --select path:models/chains/evm/ethereum

# Specific layer
dbt test --select path:models/chains/evm/ethereum/flipside/silver
```

---

## Design Decisions

### Genesis Transactions Handling
- **RAW**: Separate parquet unpack
- **Bronze**: Schema-aligned with regular transactions, includes `fallback_price` ($0.31)
- **Silver**: Unified into `silver_ethereum_transactions` via UNION ALL
- **Gold/UNIFIED**: Transparent - no separate table needed
- **Rationale**: Genesis transactions are now part of the transactions table from Silver onwards

### Multi-Source Architecture
- **Current**: Silver and Gold within `flipside/` since only one source exists
- **Future**: When Dune (or other sources) are added:
  1. Keep `flipside/bronze/` and `dune/bronze/` (source-specific normalization)
  2. Move `silver/` and `gold/` to `ethereum/` level
  3. Silver unifies all bronze sources with deduplication logic
  4. Gold provides final standardized output

**Benefits:**
- Source-specific normalization isolated in Bronze
- Easy to add/remove sources without touching others
- Clear separation: Bronze = provider-specific, Silver = unification
- Source lineage preserved via `source_system` column

### No Builder Enrichment in Core Blocks
- Core `gold_ethereum_blocks` has raw `miner` address only
- No `builder_name`, `censors`, `entity`, `category` fields
- **Rationale**: MEV builders are post-merge Ethereum-specific concept
- **Phase 2**: Build `OUTPUT.ETHEREUM.fact_ethereum_blocks_enriched`

---

## Schema Contracts

All Silver/Gold fact tables follow standardized schemas to enable:
1. Cross-chain queries in GOLD.UNIFIED
2. Reusable patterns across chains
3. Consistent downstream consumption

**Core columns present in all EVM chain tables:**
- `block_number`, `block_timestamp`, `block_date`
- `transaction_hash`, `transaction_index`
- `artemis_chain_id` (immutable chain identifier from `dim_chains` - used as PK/FK)
- `vm_type` (VM type identifier from `dim_chains`, e.g., 'evm')
- Normalized address columns (lowercase)
- `source_system`, `ingested_at`, `updated_at`, `source_row_hash` (metadata)

**Note:** `chain` and `chain_id` strings are NOT stored in fact tables. Use `artemis_chain_id` for joins to `dim_chains` to get chain metadata.

---

## Performance Benchmarks (Projected)

**Compared to legacy `models/staging/ethereum/`:**

| Metric | Legacy | NextGen (Est.) | Improvement |
|--------|--------|----------------|-------------|
| Incremental run time | ~40 min | ~12 min | **70% faster** |
| Address joins | Baseline | 3-5x faster | Address norm |
| Merge operations | Baseline | 2-4x faster | Row hashing |
| Schema changes | Silent | Forced error | Safety |

---

## Validation & Testing

### Data Quality Checks
- ✅ Unique key constraints on all incremental tables
- ✅ Not-null constraints on critical columns
- ✅ Recency checks (events/transactions/blocks within 6 hours) - conditionally skipped in test mode
- ✅ Schema validation (`artemis_chain_id` present, no uppercase addresses)
- ✅ Address normalization validation (all addresses lowercase)

### Test Mode Support
All RAW and GOLD layer models support test mode via `test_mode_filter` macro:
```bash
# Test with default (last 14 days)
dbt build --select chains.evm.ethereum.* --vars '{"test_mode": true}'

# Test with custom date range
dbt build --select chains.evm.ethereum.* \
  --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-08"}'
```

See [`TESTING_COMMANDS.md`](../../../TESTING_COMMANDS.md) and [`TESTING_GUIDE.md`](../../../TESTING_GUIDE.md) for detailed testing workflows.

---

## Next Steps

### Phase 2: Add More EVM Chains
- Copy this pattern for Base, Arbitrum, Optimism
- Update `chains/evm/all/` tables with UNION ALL additions
- Verify schema consistency across chains

### Phase 3: Add Additional Sources
- Add Dune as second source for Ethereum
- Move Silver/Gold to `ethereum/` level
- Implement deduplication logic
- Validate data quality across sources

### Phase 4: OUTPUT Layer
- Build Ethereum-specific analytics in `models/outputs/ethereum/`
- Migrate MEV builder enrichment
- Migrate ETF tracking, staking metrics, DA metrics

### Phase 5: Dimension Migration
- Migrate `dim_events`, `dim_assets`, `dim_coingecko_*` to nextgen
- Remove cross-project dependencies
- Full isolation achieved

---

## Extensibility

This pattern is **directly reusable** for:
- Base, Arbitrum, Optimism, Polygon (L2s)
- Avalanche, BNB Chain (alt L1s)
- Any future EVM-compatible chain

**To add a new EVM chain:**
1. Add chain to `dimensions/chains/seeds/chains_seed.csv`
2. Run `dbt seed --select chains_seed` and `dbt run --select +dim_chains`
3. Copy `ethereum/` folder → `<chain>/`
4. Update source names in `<chain>_sources.yml`
5. Update `dbt_project.yml` with chain config
6. Update bronze models to reference correct chain in `dim_chains` join
7. Add to `chains/evm/all/` union tables
8. Run full refresh
9. **Estimated time:** 2-4 hours per chain (after Ethereum pattern proven)

**To add a new source for Ethereum:**
1. Create `ethereum/<source>/raw/` and `ethereum/<source>/bronze/`
2. Implement source-specific normalization in Bronze
3. Move `silver/` and `gold/` to `ethereum/` level
4. Update Silver to UNION ALL all bronze sources
5. Implement deduplication strategy
6. **Estimated time:** 4-6 hours per source

---

## Related Documentation

- [`../../README.md`](../../README.md) - Chains pipeline overview
- [`../../evm/all/`](../../evm/all/) - EVM-specific unified tables
- [`../../unified/README.md`](../../unified/README.md) - Cross-VM unified tables
- [`../../../dimensions/chains/README.md`](../../../dimensions/chains/README.md) - Chains dimension table
- [`../../../outputs/chain_derived/evm/`](../../../outputs/chain_derived/evm/) - EVM outputs layer
- [`../../../TESTING_COMMANDS.md`](../../../TESTING_COMMANDS.md) - Testing guide
- [`../../../TESTING_GUIDE.md`](../../../TESTING_GUIDE.md) - Test mode usage
