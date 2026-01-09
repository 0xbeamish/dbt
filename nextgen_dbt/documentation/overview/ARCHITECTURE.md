# NextGen DBT Architecture

## Overview

The NextGen DBT project implements a multi-chain, multi-VM blockchain data pipeline optimized for scalability, maintainability, and extensibility. The architecture follows a layered medallion approach (RAW → BRONZE → SILVER → GOLD → CORE) with unified cross-chain tables at each level.

---

## Directory Structure

```
nextgen_dbt/
├── models/
│   ├── chains/                    # Chain-specific data processing
│   │   ├── evm/                   # EVM-specific processing
│   │   │   ├── ethereum/          # Ethereum chain (L1)
│   │   │   │   └── flipside/      # Source provider (Flipside)
│   │   │   │       ├── raw/       # RAW layer (incremental views)
│   │   │   │       ├── bronze/    # BRONZE layer (normalization)
│   │   │   │       ├── silver/    # SILVER layer (standardization)
│   │   │   │       └── gold/      # GOLD layer (production-ready)
│   │   │   ├── kaia/              # Kaia chain (L1)
│   │   │   │   └── dune/          # Source provider (Dune)
│   │   │   │       ├── raw/       # RAW, BRONZE, SILVER, GOLD layers
│   │   │   ├── abstract/          # Abstract chain (L2)
│   │   │   │   └── goldsky/       # Source provider (Goldsky)
│   │   │   │       ├── raw/       # RAW, BRONZE, SILVER, GOLD layers
│   │   │   ├── base/              # Base chain (future - L2)
│   │   │   ├── arbitrum/          # Arbitrum chain (future - L2)
│   │   │   └── all/               # EVM unified tables (3 providers)
│   │   │       ├── fact_evm_blocks.sql
│   │   │       ├── fact_evm_events.sql
│   │   │       ├── fact_evm_transactions.sql
│   │   │       └── fact_evm_traces.sql
│   │   ├── movevm/                # MoveVM chains (future)
│   │   │   ├── sui/
│   │   │   ├── aptos/
│   │   │   └── all/
│   │   └── unified/               # Cross-VM unified tables (future)
│   │
│   ├── core/                      # Core processed tables
│   │   └── evm/                   # EVM-specific core tables
│   │       ├── fact_evm_decoded_events.sql
│   │       ├── fact_evm_token_transfers.sql
│   │       ├── fact_evm_native_transfers.sql
│   │       ├── fact_evm_transfers.sql
│   │       ├── fact_evm_address_credits.sql
│   │       ├── fact_evm_address_debits.sql
│   │       └── agg_evm_address_balances.sql
│   │
│   └── dimensions/                # Shared dimension tables
│       ├── chains/                # Chain metadata (SCD Type 2)
│       ├── protocols/             # Protocol metadata (SCD Type 2)
│       ├── protocol_contracts/    # Protocol contract addresses (SCD Type 2)
│       ├── coingecko_token_contracts/  # Token metadata
│       └── coingecko_token_prices/     # Pricing data
│
├── macros/
│   └── utils/                     # Utility macros
│       ├── chain_aware_incremental_filter.sql
│       ├── incremental_processing.sql
│       ├── hash_based_incremental_filter.sql
│       └── test_mode_filter.sql
│
└── seeds/                         # Static reference data
    └── chains_seed.csv
```

---

## Layer Architecture

### RAW Layer
**Location:** `models/chains/{vm}/{chain}/{source}/raw/`
**Database/Schema:** `RAW.{CHAIN}` (e.g., `RAW.ETHEREUM`)
**Purpose:** Expose source systems with minimal transformation

**Characteristics:**
- Incremental tables (not views)
- Explicit column selection (prevents schema drift)
- Type enforcement (explicit casting)
- Source-specific (one folder per provider: flipside, dune, etc.)
- Variable-controlled lookback for incremental filtering
- Test mode support via `test_mode_filter` macro

**Key Features:**
- Pass-through from source with type safety
- Explicit column ordering (matches source CSVs)
- Date-based incremental filtering
- No business logic

---

### BRONZE Layer
**Location:** `models/chains/{vm}/{chain}/{source}/bronze/`
**Database/Schema:** `BRONZE.{CHAIN}` (e.g., `BRONZE.ETHEREUM`)
**Purpose:** Provider-specific normalization + metadata enrichment

**Transformations:**
- ✅ **Address normalization:** All addresses lowercased
- ✅ **Row hashing:** MD5 hash of mutable content columns (`source_row_hash`)
- ✅ **Chain metadata:** Injects `artemis_chain_id` and `vm_type` from `dim_chains`
- ✅ **Date computation:** Creates `block_date` from `block_timestamp` for clustering
- ✅ **Metadata columns:** Adds `source_system`, `ingested_at`, `updated_at`
- ✅ **Genesis handling:** Separate model for genesis transactions with fallback pricing
- ✅ **Provider-specific normalization:**
- ✅ **Flipside (Ethereum)**: Gas prices in Gwei → multiply by 1e9 to convert to Wei
- ✅ **Dune (Kaia)**: Gas prices already in Wei, hex value conversion to decimal
- ✅ **Goldsky (Abstract)**: Gas prices in Wei, L2 `l1_fee` field populated

**Incremental Strategy:**
- Date-based filtering on source (3-day lookback)
- Hash-based change detection (skip unchanged records)
- Dual-filter approach: performance + change detection

**Clustering:** `cluster_by=["block_date"]`

**Key Insight:** Provider-specific transformations are isolated to Bronze layer; Silver/Gold layers are 100% identical across all providers.

---

### SILVER Layer
**Location:** `models/chains/{vm}/{chain}/{source}/silver/`
**Database/Schema:** `SILVER.{CHAIN}` (e.g., `SILVER.ETHEREUM`)
**Purpose:** VM-agnostic standardized fact tables

**Transformations:**
- ✅ **Transaction enrichment:** Events get `tx_from_address`, `tx_to_address`
- ✅ **Hash recomputation:** Events recompute hash to include enrichment
- ✅ **UNION ALL:** Combines regular + genesis transactions
- ✅ **Schema standardization:** VM-agnostic column names
- ✅ **Metadata carryforward:** Preserves `artemis_chain_id`, `vm_type`, `source_row_hash`

**Incremental Strategy:**
- Date-based filtering (3-day lookback)
- Hash-based change detection
- Transactions: Combines bronze_transactions + bronze_genesis via UNION ALL

**Clustering:** `cluster_by=["block_date"]`

---

### GOLD Layer
**Location:** `models/chains/{vm}/{chain}/{source}/gold/`
**Database/Schema:** `GOLD.{CHAIN}` (e.g., `GOLD.ETHEREUM`)
**Purpose:** Production-grade tables with final schema validation

**Characteristics:**
- **Materialization:** `materialized="view"` (NOT incremental)
- Thin selects from Silver (minimal transformation)
- 100% schema consistency (enables cross-chain union)
- Clustering and incremental logic handled in Silver layer
- Final validation tests
- Ready for cross-chain union in unified layer

**Why Views?**
- Silver layer already handles incremental logic and clustering
- Gold layer provides clean abstraction for cross-chain consumption
- Avoids double-processing and maintains single source of truth in Silver
- Consistent pattern across all 3 providers (Flipside, Dune, Goldsky)

**Schema Files:** Each Gold layer MUST have `schema.yml` defining:
- Column names, data types, descriptions
- Tests (unique, not_null, relationships)
- Data contract documentation for downstream consumers

**Clustering:** Inherited from Silver (`block_date`)

---

### Unified Layer (chains/{vm}/all/)
**Location:** `models/chains/{vm}/all/`
**Database/Schema:** `GOLD.{VM}` (e.g., `GOLD.EVM`)
**Purpose:** Cross-chain union within a VM type

**Models:**
- `fact_evm_blocks` - UNION ALL of all EVM chain blocks
- `fact_evm_events` - UNION ALL of all EVM chain events
- `fact_evm_transactions` - UNION ALL of all EVM chain transactions
- `fact_evm_traces` - UNION ALL of all EVM chain traces

**Key Features:**
- ✅ **Chain-aware incremental:** New chains get full load, existing chains get 3-day incremental
- ✅ **Hash-based filtering:** Skips unchanged records (90-95% efficiency gain, 1% typical change rate)
- ✅ **SELECT *:** Schemas aligned in Gold layer for maintainability
- ✅ **VM metadata:** Carries forward `artemis_chain_id`, `vm_type` from Gold
- ✅ **Multi-provider:** Supports Flipside, Dune, Goldsky with identical Gold schemas

**Incremental Strategy:**
- Uses `chain_aware_incremental_filter` macro
- New chain detection via `existing_chains` CTE
- Date filtering + hash filtering
- 3-day lookback for existing chains

**Clustering:** `cluster_by=["artemis_chain_id", "block_date"]`

**Adding New Chains:**
Simply add UNION ALL clause:
```sql
UNION ALL
select * from {{ ref("gold_base_events") }} gb
where {{ chain_aware_incremental_filter(
    table_alias='gb',
    unique_key_columns=['transaction_hash', 'event_index'],
    date_column='block_date',
    hash_column='source_row_hash',
    lookback_days=3
) }}
```

---

### CORE Layer
**Location:** `models/core/{vm}/`
**Database/Schema:** `CORE.{VM}` (e.g., `CORE.EVM`)
**Purpose:** Business logic transformations and enrichment

**Models:**
1. **fact_evm_decoded_events** - Event logs decoded via UDF, joined to `dim_events_silver`
2. **fact_evm_token_transfers** - ERC-20 transfers + USDT Issue/Redeem, priced in USD
3. **fact_evm_native_transfers** - Native token transfers (from traces, transactions, gas fees)
4. **fact_evm_transfers** - UNION of token + native transfers
5. **fact_evm_address_credits** - Inbound transfers by address
6. **fact_evm_address_debits** - Outbound transfers by address
7. **agg_evm_address_balances** - Running balances via window functions

**Key Features:**
- ✅ **Two-stage filtering:** Upstream hash → Enrichment hash
- ✅ **Chain-aware:** New chains get full load automatically
- ✅ **Pricing enrichment:** Daily token prices via `dim_daily_token_prices_by_id`
- ✅ **USD calculations:** All transfers valued in USD
- ✅ **USDT standardization:** Maps Issue/Redeem to Transfer pattern

**Incremental Strategy:**
- Stage 1: Filter using upstream hash (efficient)
- Stage 2: Filter using enrichment hash (detects dimension updates)
- Balances: Chain-aware date filtering (no hash - aggregate model)

**Clustering:** `cluster_by=["artemis_chain_id", "block_date"]`

---

## Database/Schema Organization

### Databases

| Database | Purpose | Contents |
|----------|---------|----------|
| `RAW` | Source data | Raw incremental tables from providers |
| `BRONZE` | Normalized data | Address normalized, row hashed, chain metadata |
| `SILVER` | Standardized data | VM-agnostic schemas, enriched |
| `GOLD` | Production data | Final schemas, unified cross-chain tables |
| `CORE` | Business logic | Decoded events, transfers, balances |

### Schemas

**Chain-specific schemas:**
- `RAW.ETHEREUM`, `RAW.BASE`, etc.
- `BRONZE.ETHEREUM`, `BRONZE.BASE`, etc.
- `SILVER.ETHEREUM`, `SILVER.BASE`, etc.
- `GOLD.ETHEREUM`, `GOLD.BASE`, etc.

**VM-specific schemas:**
- `GOLD.EVM` - Unified EVM tables (all EVM chains)
- `GOLD.MOVEVM` - Unified MoveVM tables (future)
- `CORE.EVM` - EVM business logic
- `CORE.MOVEVM` - MoveVM business logic (future)

**Shared schemas:**
- `GOLD.CHAIN_METADATA` - Chain dimension tables
- `GOLD.PROTOCOL_METADATA` - Protocol and protocol_contracts dimension tables
- `GOLD.COINGECKO_TOKEN_PRICES` - Pricing data
- `GOLD.COINGECKO_TOKEN_CONTRACTS` - Token metadata

---

## Key Design Principles

### 1. Combine Early, Filter Late
Data is unified at the Gold layer and filtered downstream. This enables:
- Single source of truth for each VM type
- Automatic inclusion of new chains
- Simplified downstream queries

### 2. Chain-Aware Incremental Loading
New chains get full historical load, existing chains get incremental:
```sql
-- Existing chains
{% if is_incremental() %}
    select distinct artemis_chain_id from {{ this }}
{% else %}
    select null::varchar as artemis_chain_id where false
{% endif %}
```

### 3. Hash-Based Change Detection
Skip unchanged records for 90-95% efficiency gain (based on 1% typical change rate):
```sql
md5(concat_ws('|',
    coalesce(column1, ''),
    coalesce(column2, ''),
    ...
)) as source_row_hash
```

**Production Performance** (Ethereum example):
- Lookback window: 3M transactions (3 days)
- Changed transactions: 30K (1%)
- Skipped: 2.97M transactions (99%)
- Time savings: ~60-120 seconds → ~5-10 seconds per layer

### 4. Date-Based Clustering
All tables clustered by `block_date` (or `artemis_chain_id, block_date`) for optimal micro-partition pruning.

### 5. Immutable Chain Identifiers
Use `artemis_chain_id` (not string names) for joins to `dim_chains`.

### 6. VM-Agnostic at Silver
Silver layer uses VM-agnostic schemas to enable future cross-VM unification.

---

## Extensibility

### Adding a New EVM Chain (e.g., Base)

**Time estimate:** 2-4 hours

**Proven Pattern:** Successfully implemented for 3 chains across 3 different providers:
- **Ethereum** (Flipside): L1 chain, established the standard (2015-present)
- **Kaia** (Dune): L1 chain, validated provider-agnostic design (2019-present)
- **Abstract** (Goldsky): L2 chain, confirmed L2 support with `l1_fee` fields (2024-present)

**Steps:**
1. Add chain to `seeds/chains_seed.csv`
2. Run `dbt seed --select chains_seed && dbt run --select +dim_chains`
3. Copy existing chain folder (use Abstract for L2, Ethereum/Kaia for L1)
4. Update source references in `{chain}_sources.yml`
5. Update Bronze models to reference correct chain in `dim_chains` join
6. Add UNION ALL to `chains/evm/all/*.sql`:
   ```sql
   UNION ALL
   select * from {{ ref("gold_base_events") }}
   where {{ chain_aware_incremental_filter(...) }}
   ```
7. Run `dbt build --select +chains.evm.all.* --full-refresh`

**Core layer automatically includes new chain** - zero code changes needed!

**L1 vs L2 Considerations:**
- **L1 chains:** `l1_fee` and `l1_transaction_metadata` are NULL
- **L2 chains:** These fields are populated with L1 data availability costs
- **Schema compatibility:** Both use identical Gold schema (L1 NULL-pads L2 fields)

### Adding a New VM Type (e.g., MoveVM)

**Time estimate:** 1-2 weeks

**Steps:**
1. Create `chains/movevm/{chain}/` structure
2. Implement RAW → BRONZE → SILVER → GOLD layers
3. Create `chains/movevm/all/` unified tables
4. Create `core/movevm/` business logic (adapt from EVM patterns)
5. Update `chains/unified/` to UNION EVM + MoveVM (when ready)

---

## Performance Optimizations

### 1. Micro-Partition Pruning
- All tables clustered by date columns
- Filters aligned with clustering keys
- Snowflake can skip 90%+ of partitions

### 2. Hash-Based Filtering
- Skips 90-95% of rows (unchanged records, 1% typical change rate)
- Reduces merge key comparison overhead
- Faster merges via smaller working sets
- **Proven across 3 providers:** Flipside (Ethereum), Dune (Kaia), Goldsky (Abstract)

### 3. Address Normalization
- 3-5x faster joins (lowercase at Bronze)
- Eliminates expensive `LOWER()` calls
- Enables index usage

### 4. Chain-Aware Logic
- New chains: Full load (necessary)
- Existing chains: 3-day incremental (efficient)
- No unnecessary reprocessing when adding chains

### 5. Two-Stage Filtering
- Stage 1: Filter using upstream hash (before enrichment)
- Stage 2: Filter using enrichment hash (after enrichment)
- Reduces expensive operations (UDF calls, pricing joins)

---

## Testing Support

### Test Mode
All RAW and GOLD layer models support test mode:
```bash
# Default: Last 14 days
dbt build --select chains.evm.ethereum.* --vars '{"test_mode": true}'

# Custom range
dbt build --select chains.evm.ethereum.* \
  --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-08"}'
```

**How it works:**
- `test_mode_filter` macro adds date range filter
- Relative dates (14 days ago → today) by default
- Overridable with custom dates
- Genesis transactions use LIMIT instead of dates

---

## Schema Contract

### Per-Chain Gold Tables
All Gold tables within a VM type must have:
- Identical column names
- Identical data types
- Identical column ordering
- `artemis_chain_id` column (immutable chain identifier)
- `vm_type` column (VM type identifier)
- `block_date` column (computed at Bronze, flows through pipeline)

This contract enables clean UNION ALL operations in the unified layer.

### Unique Keys
Pattern across all models:
- **Transactional models:** `[business_key, artemis_chain_id]`
- **Aggregate models:** `[grouping_keys, block_date, artemis_chain_id]`
- **No `vm_type` in unique keys** (redundant with `artemis_chain_id`)

### Clustering Keys
Pattern across all models:
- **Chain-specific:** `cluster_by=["block_date"]`
- **Unified/Core:** `cluster_by=["artemis_chain_id", "block_date"]`
- **Never `vm_type`** (1:1 with chain_id in VM-specific tables)

---

## Related Documentation

- [PROCESS_FLOW.md](./PROCESS_FLOW.md) - Detailed data flow through layers
- [OVERVIEW.md](./OVERVIEW.md) - Key features and capabilities
- [DIMENSIONS.md](./DIMENSIONS.md) - Dimension tables documentation
- [MACROS.md](./MACROS.md) - Macro documentation and usage
- [models/chains/README.md](../models/chains/README.md) - Chains pipeline overview
- [models/core/evm/agents/roadmaps/](../models/core/evm/agents/roadmaps/) - Future roadmaps
