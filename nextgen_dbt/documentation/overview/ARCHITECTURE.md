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
│   │   │   ├── arbitrum/          # Arbitrum chain (L2, Flipside)
│   │   │   ├── avalanche/         # Avalanche chain (L1, Flipside)
│   │   │   ├── bsc/               # BSC chain (L1, Flipside)
│   │   │   ├── berachain/         # Berachain (L1, Goldsky)
│   │   │   ├── celo/              # Celo chain (L2 OP Stack, Goldsky)
│   │   │   ├── gnosis/            # Gnosis chain (L1, Flipside)
│   │   │   ├── optimism/          # Optimism chain (L2, Flipside)
│   │   │   ├── polygon/           # Polygon chain (L2, Flipside)
│   │   │   ├── tron/              # Tron chain (L1, SonarX)
│   │   │   ├── ...                # + 13 more chains (28 total, 26 enabled)
│   │   │   └── _all/              # EVM unified tables (+enabled: true)
│   │   │       ├── fact_evm_blocks.sql
│   │   │       ├── fact_evm_events.sql
│   │   │       ├── fact_evm_transactions.sql
│   │   │       └── fact_evm_traces.sql
│   │   ├── movevm/                # MoveVM chains (future, placeholder only)
│   │   │   └── PLACEHOLDER.md
│   │
│   ├── core/                      # Core processed tables (dbt_project default +enabled: false, key models override to enabled=true)
│   │   └── evm/                   # EVM-specific core tables
│   │       ├── fact_evm_decoded_events.sql     # enabled=true → GOLD.EVM
│   │       ├── fact_evm_token_transfers.sql    # enabled=true → GOLD.EVM
│   │       ├── fact_evm_native_transfers.sql   # disabled → CORE.EVM (inherits +enabled: false)
│   │       ├── fact_evm_transfers.sql          # disabled → CORE.EVM (inherits +enabled: false)
│   │       ├── fact_evm_address_credits.sql    # disabled → CORE.EVM
│   │       ├── fact_evm_address_debits.sql     # disabled → CORE.EVM
│   │       ├── agg_evm_address_balances.sql    # disabled → CORE.EVM
│   │       ├── eoa_addresses.sql               # enabled=true → GOLD.EVM
│   │       ├── vw_evm_decoded_events_current.sql  # enabled=true → GOLD.EVM (view)
│   │       ├── vw_evm_decoded_events_as_of.sql    # enabled=true → GOLD.EVM (view)
│   │       ├── vw_evm_token_transfers_enriched.sql # enabled=true → GOLD.EVM (view)
│   │       ├── vw_evm_token_transfers_asof.sql     # enabled=true → GOLD.EVM (view)
│   │       ├── vw_evm_token_transfers_labeled.sql  # enabled=true → GOLD.EVM (view)
│   │       └── vw_evm_labeled_address_balances.sql # disabled → CORE.EVM
│   │
│   └── dimensions/                # Shared dimension tables
│       ├── chains/                # Chain metadata (SCD Type 2)
│       ├── protocols/             # Protocol metadata (SCD Type 2)
│       ├── protocol_contracts/    # Protocol contract addresses (SCD Type 2)
│       ├── coingecko/                    # CoinGecko parent (identity → price)
│       │   ├── token_contracts/          # Token metadata
│       │   └── token_prices/             # Pricing data
│       ├── events_metadata/       # Event signature classification (topic_zero → event_name/type/category)
│       ├── address_labels/        # Address classification (disabled)
│       └── equities/              # Equity/stock metadata
│
├── macros/
│   ├── config/                    # Configuration macros (source of truth)
│   │   ├── evm_chains_config.sql  # Chain registry + token_transfers_enabled_chains()
│   │   ├── gold_schema.sql        # Gold layer column definitions
│   │   ├── event_classification_config.sql
│   │   └── token_transfer_extraction_config.sql
│   ├── incremental/               # Incremental filtering macros
│   │   ├── build_chain_date_cte_filter.sql
│   │   ├── build_chain_date_pred_filter.sql
│   │   ├── build_chain_contract_date_cte_filter.sql
│   │   ├── build_chain_contract_date_pred_filter.sql
│   │   ├── build_chain_event_date_cte_filter.sql
│   │   ├── build_chain_event_date_pred_filter.sql
│   │   ├── build_date_cte_filter.sql
│   │   ├── build_date_pred_filter.sql
│   │   └── build_hash_based_filter.sql
│   ├── helpers/                     # Helper utilities
│   │   ├── get_lookback_days.sql
│   │   ├── log_run_configuration.sql
│   │   ├── normalize_numeric_for_hash.sql
│   │   └── set_warehouse_for_run.sql
│   ├── sql_operations/             # SQL generation macros
│   │   ├── build_evm_union_all_sql.sql
│   │   ├── build_token_transfer_extraction.sql
│   │   └── gold_columns.sql
│   └── warehouse/                 # Warehouse selection
│       ├── dynamic_warehouse_prehook.sql
│       └── set_clustering_key.sql
│
└── (seeds live inside dimension model folders, not at top level)
    └── e.g., models/dimensions/chains/seeds/chains_seed.csv
```

---

## Layer Architecture

### RAW Layer
**Location:** `models/chains/{vm}/{chain}/{source}/raw/`
**Database/Schema:** `RAW.{CHAIN}` (e.g., `RAW.ETHEREUM`)
**Purpose:** Expose source systems with minimal transformation

**Characteristics:**
- Materialization varies by chain (some incremental, some view)
- Explicit column selection (prevents schema drift)
- Type enforcement (explicit casting)
- Source-specific (one folder per provider: flipside, dune, etc.)
- Variable-controlled lookback for incremental filtering via `get_lookback_days()` combined with `build_date_cte_filter()` / `build_date_pred_filter()`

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
- ✅ **Chain metadata:** Injects `artemis_chain_id`, `chain`, and `vm_type` from `gold_chains_metadata`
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
- **Materialization:** `materialized="incremental"` with `incremental_strategy="merge"`
- Hash-based change detection via `build_hash_based_filter()`
- Column definitions centralized via `gold_columns()` / `gold_schema()` macros
- 100% schema consistency (enables cross-chain union)
- Final validation tests
- Ready for cross-chain union in unified layer

**Schema Files:** Each Gold layer MUST have `schema.yml` defining:
- Column names, data types, descriptions
- Tests (unique, not_null, relationships)
- Data contract documentation for downstream consumers

**Clustering:** `cluster_by=["block_date"]`

---

### Unified Layer (chains/{vm}/_all/)
**Location:** `models/chains/{vm}/_all/`

> **Note:** The unified EVM layer (`models/chains/evm/_all/`) is `+enabled: true` in `dbt_project.yml`. The Core layer (`models/core/evm/`) defaults to `+enabled: false` in `dbt_project.yml`, but key models (`fact_evm_decoded_events`, `fact_evm_token_transfers`, `eoa_addresses`, and associated views) override to `enabled=true` at the model level.
**Database/Schema:** `GOLD.{VM}` (e.g., `GOLD.EVM`)
**Purpose:** Cross-chain union within a VM type

**Models:**
- `fact_evm_blocks` - UNION ALL of all EVM chain blocks
- `fact_evm_events` - UNION ALL of all EVM chain events
- `fact_evm_transactions` - UNION ALL of all EVM chain transactions
- `fact_evm_traces` - UNION ALL of all EVM chain traces

**Key Features:**
- ✅ **Chain-aware incremental:** New chains get full load, existing chains get 3-day incremental
- ✅ **Delete+insert strategy:** Partition-level delete+insert on `[artemis_chain_id, block_date]` for bulk efficiency
- ✅ **SELECT *:** Schemas aligned in Gold layer for maintainability
- ✅ **VM metadata:** Carries forward `artemis_chain_id`, `vm_type` from Gold
- ✅ **Multi-provider:** Supports Flipside, Dune, Goldsky, SonarX with identical Gold schemas

**Incremental Strategy:**
- Uses `build_evm_union_all_sql` macro for chain unions
- Uses `build_chain_date_pred_filter` / `build_chain_date_cte_filter` for filtering
- New chain detection via querying target table for existing `chain` values
- Date filtering with safety buffer (predicate +1 day, CTE exact)
- 3-day lookback for existing chains
- Filters on `chain` column directly (no artemis_chain_id mapping needed)

**Clustering:** `cluster_by=["artemis_chain_id", "block_date"]`

**Adding New Chains:**
Simply add chain to the `evm_chains_config()` macro in `macros/config/evm_chains_config.sql`:
```python
{'name': 'base', 'model_ref': 'gold_base', 'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']}
```
The `build_evm_union_all_sql` macro handles:
- New chain detection (chains not in target → full load)
- Existing chain filtering (lookback window)
- Forced chain reprocessing via `fully_backfill_chains` variable

---

### CORE Layer
**Location:** `models/core/{vm}/`
**Database/Schema:** Mixed — enabled models write to `GOLD.EVM`, disabled models configured for `CORE.EVM`
**Purpose:** Business logic transformations and enrichment

**Models (enabled):**
1. **fact_evm_decoded_events** - Event logs decoded via UDF, joined to `gold_events_metadata` → `GOLD.EVM`
2. **fact_evm_token_transfers** - ERC-20 token transfers with pricing → `GOLD.EVM`
3. **eoa_addresses** - EOA address registry from transaction initiators → `GOLD.EVM`
4. **vw_evm_decoded_events_current** - Current event classifications view → `GOLD.EVM`
5. **vw_evm_decoded_events_as_of** - Point-in-time event classifications view → `GOLD.EVM`
6. **vw_evm_token_transfers_enriched** - Enriched token transfers view → `GOLD.EVM`
7. **vw_evm_token_transfers_asof** - Point-in-time token transfer view → `GOLD.EVM`
8. **vw_evm_token_transfers_labeled** - Labeled token transfer view → `GOLD.EVM`

**Models (disabled — dbt_project.yml default `+enabled: false`):**
9. **fact_evm_native_transfers** - Native token transfers (from traces, transactions, gas fees) → `CORE.EVM`
10. **fact_evm_transfers** - UNION of token + native transfers → `CORE.EVM`
11. **fact_evm_address_credits** - Inbound transfers by address → `CORE.EVM`
12. **fact_evm_address_debits** - Outbound transfers by address → `CORE.EVM`
13. **agg_evm_address_balances** - Running balances via window functions → `CORE.EVM`
14. **vw_evm_labeled_address_balances** - Labeled balance view → `CORE.EVM`

**Key Features:**
- ✅ **Two-stage filtering:** Upstream hash → Enrichment hash
- ✅ **Chain-aware:** New chains get full load automatically
- ✅ **Pricing enrichment:** Daily token prices via `daily_token_prices_by_chain`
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
| `CORE` | Business logic | Transfers, balances (disabled models only; enabled core models write to `GOLD`) |

### Schemas

**Chain-specific schemas:**
- `RAW.ETHEREUM`, `RAW.KAIA`, `RAW.ABSTRACT`, etc.
- `BRONZE.ETHEREUM`, `BRONZE.KAIA`, `BRONZE.ABSTRACT`, etc.
- `SILVER.ETHEREUM`, `SILVER.KAIA`, `SILVER.ABSTRACT`, etc.
- `GOLD.ETHEREUM`, `GOLD.KAIA`, `GOLD.ABSTRACT`, etc.

**VM-specific schemas:**
- `GOLD.EVM` - Unified EVM tables (all EVM chains) + enabled Core models (decoded_events, token_transfers, eoa_addresses, views)
- `GOLD.MOVEVM` - Unified MoveVM tables (future)
- `CORE.EVM` - Disabled EVM business logic (transfers, balances pipeline)
- `CORE.MOVEVM` - MoveVM business logic (future)

**Shared schemas:**
- `GOLD.CHAINS_METADATA` - Chain dimension tables
- `GOLD.PROTOCOLS_METADATA` - Protocol dimension tables + protocol contract addresses
- `GOLD.COINGECKO_TOKEN_PRICES` + `GOLD.COINGECKO_TOKEN_CONTRACTS` - Pricing data + token metadata (sourced from the `dimensions/coingecko/{token_prices,token_contracts}/` model trees)
- `GOLD.EVENTS_METADATA` - Event signature classification dimension
- `GOLD.EQUITIES` - Equity/stock metadata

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
-- Existing chains (detected by querying target table)
{% if is_incremental() %}
    select distinct chain from {{ this }}
{% else %}
    -- Cold start: all chains get full load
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
Use `chain` column for filtering. Use `artemis_chain_id` for unique keys and joins to `gold_chains_metadata`.

### 6. VM-Agnostic at Silver
Silver layer uses VM-agnostic schemas to enable future cross-VM unification.

---

## Extensibility

### Adding a New EVM Chain

**Time estimate:** 2-4 hours

**Proven Pattern:** Successfully implemented for 28 EVM chains across 4 providers (26 enabled, 2 disabled):
- **Goldsky** (14 chains): abstract, berachain, celo, codex, hyperevm, ink, linea, plasma, plume, soneium, story (disabled), tempo, unichain, worldchain
- **Flipside** (8 chains): ethereum, arbitrum, avalanche, base, bsc, gnosis (disabled), optimism, polygon
- **Dune** (5 chains): kaia, monad, sei, sonic, zksync
- **SonarX** (1 chain): tron

**Steps:**
1. Add chain to `models/dimensions/chains/seeds/chains_seed.csv`
2. Run `dbt seed --select chains_seed && dbt run --select +gold_chains_metadata`
3. Copy existing chain folder (use Abstract for L2, Ethereum/Kaia for L1)
4. Update source references in `{chain}_sources.yml`
5. Update Bronze models to reference correct chain in `gold_chains_metadata` join
6. Add chain to `evm_chains_config()` macro in `macros/config/evm_chains_config.sql`:
   ```python
   {'name': 'newchain', 'model_ref': 'gold_newchain', 'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']}
   ```
7. Run `dbt build --select +chains.evm._all.* --full-refresh`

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
3. Create `chains/movevm/_all/` unified tables
4. Create `core/movevm/` business logic (adapt from EVM patterns)
5. Create cross-VM unified layer (future, does not exist yet)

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
- **Proven across 4 providers:** Flipside, Dune, Goldsky, SonarX (28 EVM chains)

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
All incremental models support test mode via `get_lookback_days()`:
```bash
# Test mode: 1-day lookback for quick dev runs
dbt build --select chains.evm.ethereum.* --vars '{"test_mode": true}'

# Custom lookback (explicit always wins)
dbt build --select chains.evm.ethereum.* --vars '{"lookback_days": 7}'
```

**How it works:**
- `get_lookback_days()` returns 1-day lookback in test mode
- All filter macros (`build_date_cte_filter`, `build_date_pred_filter`, etc.) respect this automatically
- No separate `test_mode_filter` needed (removed from codebase)

---

## Schema Contract

### Per-Chain Gold Tables
All Gold tables within a VM type must have:
- Identical column names
- Identical data types
- Identical column ordering
- `artemis_chain_id` column (immutable chain identifier for unique keys)
- `chain` column (human-readable chain name for filtering)
- `vm_type` column (VM type identifier)
- `block_date` column (computed at Bronze, flows through pipeline)

This contract enables clean UNION ALL operations in the unified layer.

### Unique Keys
Pattern across all models:
- **Per-chain Gold (merge):** `[business_key, artemis_chain_id]` — row-level merge on natural keys
- **Unified layer (delete+insert):** `[artemis_chain_id, block_date]` — partition-level delete+insert for bulk efficiency
- **Core models:** Varies by model (merge or delete+insert depending on update pattern)
- **No `vm_type` in unique keys** (redundant with `artemis_chain_id`)

### Clustering Keys
Pattern across all models:
- **Chain-specific:** `cluster_by=["block_date"]`
- **Unified/Core:** `cluster_by=["artemis_chain_id", "block_date"]`
- **Never `vm_type`** (1:1 with chain_id in VM-specific tables)

---

## Related Documentation

- [OVERVIEW.md](./OVERVIEW.md) - Key features and capabilities
- [DIMENSIONS.md](./DIMENSIONS.md) - Dimension tables documentation
- [DESIGN_DECISIONS.md](./DESIGN_DECISIONS.md) - Architectural design decisions
- [MEDALLION_ARCHITECTURE.md](./MEDALLION_ARCHITECTURE.md) - Medallion pattern details
- [SCHEMA_REFERENCE.md](./SCHEMA_REFERENCE.md) - Complete schema definitions

## Macro Quick Reference

| Macro | Purpose | Location |
|-------|---------|----------|
| `evm_chains_config` | Chain registry (source of truth for unified models) | `macros/config/` |
| `gold_schema` | Gold layer column definitions | `macros/config/` |
| `gold_columns` | SELECT column list from gold_schema | `macros/sql_operations/` |
| `build_chain_date_pred_filter` | MERGE predicate for unified tables | `macros/incremental/` |
| `build_chain_date_cte_filter` | CTE WHERE clause for unified tables | `macros/incremental/` |
| `build_chain_contract_date_pred_filter` | MERGE predicate with contract filtering | `macros/incremental/` |
| `build_chain_contract_date_cte_filter` | CTE WHERE with contract filtering | `macros/incremental/` |
| `build_chain_event_date_pred_filter` | MERGE predicate with event forcing | `macros/incremental/` |
| `build_chain_event_date_cte_filter` | CTE WHERE with event forcing | `macros/incremental/` |
| `build_date_pred_filter` | Simple date predicate | `macros/incremental/` |
| `build_date_cte_filter` | Simple date CTE filter | `macros/incremental/` |
| `build_hash_based_filter` | Hash-based change detection | `macros/incremental/` |
| `build_evm_union_all_sql` | Chain UNION ALL with new chain detection | `macros/sql_operations/` |
| `build_token_transfer_extraction` | CASE SQL for token transfer field extraction | `macros/sql_operations/` |
| `dynamic_warehouse_prehook` | Dynamic warehouse selection | `macros/warehouse/` |
| `set_clustering_key` | Post-hook clustering key assignment | `macros/warehouse/` |

For macro details, see docstrings in the macro files themselves.
