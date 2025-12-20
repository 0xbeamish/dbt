# Chains Data Pipeline

**Purpose:** Multi-chain, multi-VM data pipeline with unified processing layers

---

## Overview

This directory contains the complete data pipeline from raw chain data to unified, processed outputs. The architecture follows a layered approach:

1. **Per-Chain Processing** (`chains/<vm>/<chain>/`) - RAW → BRONZE → SILVER → GOLD
2. **VM-Specific Unification** (`chains/<vm>/all/`) - UNION ALL by VM type, carries forward VM-specific attributes
3. **Cross-VM Unification** (`chains/unified/`) - UNION ALL of all VM types (currently disabled/placeholder)
4. **Output Processing** (`outputs/chain_derived/`) - Final transformations operating on VM-specific unified tables

**Phase 1 Status:** Ethereum (EVM) only  
**Phase 2+:** Will expand to Base, Arbitrum, Optimism, MoveVM (Sui, Aptos), Hypercore, etc.

---

## Data Flow Architecture

```mermaid
graph TB
    subgraph "Per-Chain Processing"
        ETH[Ethereum<br/>RAW → BRONZE → SILVER → GOLD]
        BASE[Base<br/>RAW → BRONZE → SILVER → GOLD]
        ARB[Arbitrum<br/>RAW → BRONZE → SILVER → GOLD]
        SUI[Sui<br/>RAW → BRONZE → SILVER → GOLD]
        APT[Aptos<br/>RAW → BRONZE → SILVER → GOLD]
    end
    
    subgraph "VM-Specific Unified"
        EVM_ALL[chains/evm/all/<br/>fact_evm_*<br/>Carries: artemis_chain_id<br/>vm_type from dim_chains<br/>Chain-aware incremental]
        MOVEVM_ALL[chains/movevm/all/<br/>fact_movevm_*<br/>Carries: artemis_chain_id<br/>vm_type from dim_chains<br/>MoveVM-specific logic]
        HYPERCORE_ALL[chains/hypercore/all/<br/>fact_hypercore_*<br/>Carries: artemis_chain_id<br/>vm_type from dim_chains<br/>Hypercore-specific logic]
    end
    
    subgraph "Cross-VM Unified"
        UNIFIED[chains/unified/<br/>fact_blocks<br/>fact_transactions<br/>fact_events<br/>fact_traces<br/>No VM prefix]
    end
    
    subgraph "Output Processing"
        OUTPUTS_EVM[outputs/chain_derived/evm/<br/>fact_evm_decoded_events<br/>fact_evm_token_transfers<br/>fact_evm_native_transfers<br/>fact_evm_transfers<br/>fact_evm_address_credits<br/>fact_evm_address_debits<br/>agg_evm_address_balances]
        OUTPUTS_UNIFIED[outputs/chain_derived/unified/<br/>Cross-VM outputs<br/>(placeholder)]
    end
    
    ETH --> EVM_ALL
    BASE --> EVM_ALL
    ARB --> EVM_ALL
    SUI --> MOVEVM_ALL
    APT --> MOVEVM_ALL
    
    EVM_ALL --> OUTPUTS_EVM
    MOVEVM_ALL --> OUTPUTS_EVM
    HYPERCORE_ALL --> OUTPUTS_EVM
    
    EVM_ALL --> UNIFIED
    MOVEVM_ALL --> UNIFIED
    HYPERCORE_ALL --> UNIFIED
    
    UNIFIED --> OUTPUTS_UNIFIED
    
    style ETH fill:#e1f5ff
    style BASE fill:#e1f5ff
    style ARB fill:#e1f5ff
    style SUI fill:#fff4e1
    style APT fill:#fff4e1
    style EVM_ALL fill:#d4edda
    style MOVEVM_ALL fill:#fff4e1
    style HYPERCORE_ALL fill:#f8d7da
    style UNIFIED fill:#cfe2ff
    style OUTPUTS_EVM fill:#d1ecf1
    style OUTPUTS_UNIFIED fill:#e1f5ff
```

---

## Folder Structure Requirements

### Per-Chain Folder Structure (`chains/<vm>/<chain>/`)

Each chain must follow this structure:

```
chains/<vm>/<chain>/
├── <source>/              # Source provider (e.g., flipside, dune)
│   ├── raw/               # RAW layer models
│   │   ├── <chain>_sources.yml
│   │   ├── raw_<chain>_blocks.sql
│   │   ├── raw_<chain>_events.sql
│   │   ├── raw_<chain>_transactions.sql
│   │   ├── raw_<chain>_traces.sql
│   │   └── schema.yml
│   ├── bronze/             # BRONZE layer models
│   │   ├── bronze_<chain>_blocks.sql
│   │   ├── bronze_<chain>_events.sql
│   │   ├── bronze_<chain>_transactions.sql
│   │   ├── bronze_<chain>_traces.sql
│   │   └── schema.yml
│   ├── silver/             # SILVER layer models
│   │   ├── silver_<chain>_blocks.sql
│   │   ├── silver_<chain>_events.sql
│   │   ├── silver_<chain>_transactions.sql
│   │   ├── silver_<chain>_traces.sql
│   │   └── schema.yml
│   └── gold/               # GOLD layer models
│       ├── gold_<chain>_blocks.sql
│       ├── gold_<chain>_events.sql
│       ├── gold_<chain>_transactions.sql
│       ├── gold_<chain>_traces.sql
│       └── schema.yml
└── README.md               # Chain-specific documentation
```

**Required Models per Layer:**
- **RAW**: 4-5 models (blocks, events, transactions, traces, optionally genesis)
- **BRONZE**: 4-5 models (same as RAW, with normalization)
- **SILVER**: 4 models (blocks, events, transactions, traces)
- **GOLD**: 4 models (blocks, events, transactions, traces)

### VM-Specific Unified Folder (`chains/<vm>/all/`)

Each VM type must have an `all/` folder with unified models:

```
chains/<vm>/all/
├── fact_<vm>_blocks.sql
├── fact_<vm>_events.sql
├── fact_<vm>_transactions.sql
└── fact_<vm>_traces.sql
```

**Requirements:**
- Must use `chain_aware_incremental_filter` macro for incremental loading
- Must cluster by `["artemis_chain_id", "block_date"]`
- Must include `artemis_chain_id` and `vm_type` in unique keys
- Must use `SELECT *` from Gold tables (schema alignment enforced upstream)

### Cross-VM Unified Folder (`chains/unified/`)

Master unified folder (currently placeholders):

```
chains/unified/
├── fact_blocks.sql
├── fact_events.sql
├── fact_transactions.sql
├── fact_traces.sql
└── README.md
```

**Requirements:**
- Must follow identical schemas across all VM types
- Must include `artemis_chain_id` and `vm_type` columns
- Currently disabled until cross-VM schema alignment is complete

### Outputs Folder (`outputs/chain_derived/`)

VM-specific and cross-VM outputs:

```
outputs/chain_derived/
├── <vm>/                   # VM-specific outputs (e.g., evm/)
│   ├── fact_<vm>_decoded_events.sql
│   ├── fact_<vm>_token_transfers.sql
│   ├── fact_<vm>_native_transfers.sql
│   ├── fact_<vm>_transfers.sql
│   ├── fact_<vm>_address_credits.sql
│   ├── fact_<vm>_address_debits.sql
│   └── agg_<vm>_address_balances.sql
└── unified/                # Cross-VM outputs (placeholders)
    └── (same structure as <vm>/)
```

**Requirements:**
- Must include `artemis_chain_id` and `vm_type` in all models
- Must use `artemis_chain_id` for joins to `dim_chains`
- Must cluster by `["artemis_chain_id", "block_date"]` (or similar)

---

## Architecture Layers

### 1. Per-Chain Processing (`chains/<vm>/<chain>/`)

Each chain follows the standard RAW → BRONZE → SILVER → GOLD pattern:

**Example: `chains/evm/ethereum/`**
- **RAW** (`raw/`) - Incremental tables from source systems with type enforcement
- **BRONZE** (`bronze/`) - Provider-specific normalization, address lowercasing, row hashing, chain metadata
- **SILVER** (`silver/`) - VM-agnostic standardization, transaction enrichment, hash recomputation
- **GOLD** (`gold/`) - Production-grade tables with schema validation and clustering

**Key Features:**
- **Address normalization** in Bronze (lowercase all addresses)
- **Row hashing** for incremental efficiency (`source_row_hash`)
- **Chain metadata** from `dim_chains` dimension table (`artemis_chain_id`, `vm_type`) - sourced at Bronze layer
- **Incremental filtering**: Separated hash-based (change detection) and timestamp-based (performance) filters
- **Test mode support**: `test_mode_filter` macro limits data to last 30 days for testing
- **Schema consistency** across all chains within a VM type
- **Metadata columns**: `artemis_chain_id`, `vm_type`, `source_system`, `ingested_at`, `updated_at`

**Dependency**: Bronze layer requires `dim_chains` dimension table to be built first

**Current Status:**
- ✅ Ethereum (EVM) - Complete
- 📋 Base, Arbitrum, Optimism (EVM) - Planned
- 📋 Sui, Aptos (MoveVM) - Planned
- 📋 Hypercore chains - Planned

### 2. VM-Specific Unified (`chains/<vm>/all/`)

UNION ALL of all chains within a VM type, adds VM-specific logic:

**Example: `chains/evm/all/`**
- `fact_evm_blocks` - UNION ALL of `gold_ethereum_blocks`, `gold_base_blocks`, etc.
- `fact_evm_transactions` - UNION ALL of `gold_ethereum_transactions`, `gold_base_transactions`, etc.
- `fact_evm_events` - UNION ALL of `gold_ethereum_events`, `gold_base_events`, etc.
- `fact_evm_traces` - UNION ALL of `gold_ethereum_traces`, `gold_base_traces`, etc.

**VM-Specific Attributes:**
- `vm_type` - Carried forward from Gold tables (sourced from `dim_chains` at Bronze layer)
- `artemis_chain_id` - Immutable chain identifier (sourced from `dim_chains` at Bronze layer)
- `block_date` - Computed at Bronze layer, flows through entire pipeline for clustering
- **Transfer Flags** (EVM-specific, added at outputs layer):
  - `is_token_transfer` - ERC-20 Transfer events + USDT Issue/Redeem (added in `fact_evm_decoded_events`)
  - `is_native_transfer_from_tx` - Native transfers from transactions (added in `fact_evm_traces`)
  - `is_native_transfer_from_trace` - Native transfers from traces (added in `fact_evm_traces`)
  - `is_gas_fee` - Gas fee transactions (added in `fact_evm_transactions`)

**Purpose**: Combine per-chain Gold tables into single unified base tables per VM type, with VM-specific logic applied once.

**Pattern:**
```sql
with existing_chains as (
    -- Identify which chains already exist (for chain-aware incremental loading)
    {% if is_incremental() %}
        select distinct artemis_chain_id from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
),
unified_blocks as (
    select * from {{ ref("gold_ethereum_blocks") }} ge
    where {{ chain_aware_incremental_filter('ge', 'block_timestamp') }}
    -- Future: UNION ALL select * from gold_base_blocks
    -- Future: UNION ALL select * from gold_arbitrum_blocks
)
select
    -- All columns from gold tables (including artemis_chain_id, vm_type, block_date)
    *
from unified_blocks
```

**Key Features:**
- **Chain-aware incremental loading**: New chains get full load, existing chains get 3-day incremental
- **Clustering**: Optimized for cross-chain queries (`artemis_chain_id`, `block_date`)
- **No hardcoded values**: `vm_type` and `artemis_chain_id` sourced from `dim_chains` at Bronze layer

### 3. Cross-VM Unified (`chains/unified/`)

Master union combining all VM types into single cross-VM datasets:

- **`fact_blocks`** - Block data across all VM types (no VM prefix)
- **`fact_transactions`** - Transaction data across all VM types (no VM prefix)
- **`fact_events`** - Event logs across all VM types (no VM prefix)
- **`fact_traces`** - Trace data across all VM types (no VM prefix, if applicable)

**Key Feature**: Tables have **no VM prefix** in their names (e.g., `fact_transactions`, not `fact_evm_transactions`), enabling unified processing across all VM types.

**Purpose**: Enable true cross-VM analytics and allow output layer to operate on everything at once.

**Pattern:**
```sql
with unified_transactions as (
    select * from {{ ref("fact_evm_transactions") }}
    -- Future: UNION ALL select * from fact_movevm_transactions
    -- Future: UNION ALL select * from fact_hypercore_transactions
)
select * from unified_transactions
```

See [`unified/README.md`](./unified/README.md) for details on cross-VM unified tables.

### 4. Output Processing (`outputs/chain_derived/`)

Final transformations operating on VM-specific unified tables:

**VM-Specific Outputs** (`outputs/chain_derived/<vm>/`):
- **`fact_evm_decoded_events`** - Decoded event logs with event dimension (operates on `fact_evm_events`)
- **`fact_evm_token_transfers`** - Token transfers (ERC-20 + USDT Issue/Redeem standardization)
- **`fact_evm_native_transfers`** - Native transfers (from traces, transactions, gas fees)
- **`fact_evm_transfers`** - All transfers (token + native UNION ALL)
- **`fact_evm_address_credits`** - Address credit flows (inbound transfers)
- **`fact_evm_address_debits`** - Address debit flows (outbound transfers)
- **`agg_evm_address_balances`** - Address token balances over time

**Cross-VM Outputs** (`outputs/chain_derived/unified/`):
- Placeholder models for future cross-VM unification
- Currently disabled until cross-VM schema alignment is complete

**Purpose**: Apply decoding, joining, aggregating, and windowing logic once on VM-specific unified data.

**Key Principle**: 
- **Current**: Processing operates on VM-specific unified tables (e.g., `fact_evm_events`, `fact_evm_transactions`)
- **Future**: When cross-VM unified tables are enabled, processing will operate on `chains/unified/` tables
- This enables single implementation of transfer/balance logic per VM type, with automatic inclusion of new chains

**Database/Schema**: `GOLD.OUTPUTS_EVM` (temporary location, pending `OUTPUTS` database creation)

See [`outputs/chain_derived/evm/`](../../outputs/chain_derived/evm/) for EVM outputs implementation.

---

## Schema Contract

### Per-Chain Gold Tables

All Gold tables within a VM type **must** follow identical schemas:
- Same column names
- Same data types
- Same column ordering
- Include `artemis_chain_id` column (immutable chain identifier from `dim_chains`)
- Include `vm_type` column (VM type identifier from `dim_chains`, e.g., 'evm')
- Include `block_date` column (computed at Bronze, flows through pipeline)
- **Note**: `chain` and `chain_id` strings are NOT stored in fact tables. Use `artemis_chain_id` for joins to `dim_chains` to get chain metadata.

This contract is enforced by:
1. Shared patterns in Bronze layer (sources from `dim_chains`)
2. Schema validation tests in Gold layer
3. Code review for new chains

### VM-Specific Unified Tables

All VM-specific unified tables (e.g., `fact_evm_*`) **must** include:
- All columns from Gold tables (carried forward via `SELECT *`)
- `vm_type` column (carried forward from Gold, sourced from `dim_chains` at Bronze)
- `artemis_chain_id` column (carried forward from Gold, sourced from `dim_chains` at Bronze)
- `block_date` column (computed at Bronze, flows through pipeline)
- VM-specific transfer flags (added at outputs layer, not unified layer)

### Cross-VM Unified Tables

All cross-VM unified tables (e.g., `fact_*`) **must** follow identical schemas across VM types:
- Same column names
- Same data types
- Same column ordering
- Include `vm_type` column for VM identification (carried forward from VM-specific unified tables)
- Include `artemis_chain_id` column for chain identification (carried forward from VM-specific unified tables)
- **Note**: `chain` strings are NOT stored. Use `artemis_chain_id` for joins to `dim_chains`.

This enables clean UNION ALL operations in the unified layer.

**Current Status**: Cross-VM unified tables are placeholders (disabled) until schema alignment across VM types is complete.

---

## Usage Examples

### Cross-Chain Token Transfer Volume
```sql
-- Single table query (no manual UNION ALL needed)
-- Join to dim_chains to get chain name
SELECT 
    c.chain,
    DATE_TRUNC('day', t.block_timestamp) AS date,
    COUNT(*) AS transfer_count,
    SUM(t.amount_usd) AS total_volume_usd
FROM GOLD.OUTPUTS_EVM.fact_evm_token_transfers t
INNER JOIN GOLD.CHAINS_METADATA.dim_chains c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE t.block_timestamp >= '2024-01-01'
GROUP BY 1, 2
ORDER BY 1, 2
```

### Cross-Chain Address Activity (EVM)
```sql
-- Find addresses active across multiple EVM chains
SELECT 
    from_address AS address,
    COUNT(DISTINCT t.artemis_chain_id) AS chain_count,
    ARRAY_AGG(DISTINCT c.chain) AS chains
FROM GOLD.OUTPUTS_EVM.fact_evm_transfers t
INNER JOIN GOLD.CHAINS_METADATA.dim_chains c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE t.block_timestamp >= '2024-01-01'
GROUP BY address
HAVING chain_count > 1
ORDER BY chain_count DESC
```

### Cross-Chain Native Transfer Analysis
```sql
-- Analyze native transfers across all EVM chains
SELECT 
    c.chain,
    DATE_TRUNC('day', t.block_timestamp) AS date,
    COUNT(*) AS transfer_count,
    SUM(t.amount_usd) AS total_volume_usd
FROM GOLD.OUTPUTS_EVM.fact_evm_native_transfers t
INNER JOIN GOLD.CHAINS_METADATA.dim_chains c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE t.block_timestamp >= '2024-01-01'
  AND t.is_gas_fee = false  -- Exclude gas fees
GROUP BY 1, 2
ORDER BY 1, 2
```

---

## Expansion Plan

### Phase 2: Add More EVM Chains
Add Base, Arbitrum, Optimism, Polygon, etc. to `chains/evm/all/`:

```sql
-- chains/evm/all/fact_evm_events.sql (future)
with existing_chains as (
    {% if is_incremental() %}
        select distinct artemis_chain_id from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
),
unified_events as (
    select * from {{ ref("gold_ethereum_events") }} ge
    where {{ chain_aware_incremental_filter('ge', 'block_timestamp') }}
    UNION ALL
    select * from {{ ref("gold_base_events") }} gb
    where {{ chain_aware_incremental_filter('gb', 'block_timestamp') }}
    UNION ALL
    select * from {{ ref("gold_arbitrum_events") }} ga
    where {{ chain_aware_incremental_filter('ga', 'block_timestamp') }}
    -- etc.
)
select
    -- All columns from gold tables (including artemis_chain_id, vm_type, block_date)
    *
from unified_events
```

### Phase 3: Add MoveVM Chains
Add Sui, Aptos to `chains/movevm/all/`:

```sql
-- chains/movevm/all/fact_movevm_transactions.sql (future)
with existing_chains as (
    {% if is_incremental() %}
        select distinct artemis_chain_id from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
),
unified_transactions as (
    select * from {{ ref("gold_sui_transactions") }} gs
    where {{ chain_aware_incremental_filter('gs', 'block_timestamp') }}
    UNION ALL
    select * from {{ ref("gold_aptos_transactions") }} ga
    where {{ chain_aware_incremental_filter('ga', 'block_timestamp') }}
)
select
    -- All columns from gold tables (including artemis_chain_id, vm_type, block_date)
    *
from unified_transactions
```

Then add to `chains/unified/fact_transactions.sql`:
```sql
with unified_transactions as (
    select * from {{ ref("fact_evm_transactions") }}
    UNION ALL
    select * from {{ ref("fact_movevm_transactions") }}
)
select * from unified_transactions
```

### Phase 4: Add Hypercore Chains
Follow the same pattern for Hypercore chains.

**Key Benefit**: Once a new chain is added to the unified layer, all `outputs/chain_derived/<vm>/` models automatically include it without modification.

---

## Benefits

### ✅ Simplified Queries
- Single table access vs. manual UNION ALL
- No need to know which chains exist
- Automatic inclusion of new chains

### ✅ Single Source of Truth
- All chain data in one place
- All VM data in one place
- Consistent schema across all layers

### ✅ Optimized Processing
- Transfer flags computed once at VM-specific unified layer
- Decoding, joining, aggregating done once on unified data
- Better performance with unified datasets

### ✅ Extensibility
- Easy to add new chains (just add to UNION ALL)
- Easy to add new VM types (just add to unified layer)
- Output models automatically include new chains/VMs

### ✅ Maintainability
- Logic centralized at appropriate layers
- Clear separation of concerns
- Easy to debug and test

---

## Downstream Consumers

### OUTPUT Layer
Should read from `outputs/chain_derived/<vm>/` for processed data:

```sql
-- OUTPUT.STABLECOINS.supply_by_issuer
SELECT 
    contract_address,
    SUM(balance_native) AS total_supply
FROM GOLD.OUTPUTS_EVM.agg_evm_address_balances
WHERE contract_address IN (SELECT address FROM dim_stablecoin_contracts)
GROUP BY contract_address
```

### CUSTOMERS Layer
Can read from `outputs/chain_derived/<vm>/` or `chains/<vm>/all/` depending on needs:

```sql
-- CUSTOMERS.HEDGE_FUND_A.cross_chain_whale_transfers
SELECT *
FROM GOLD.OUTPUTS_EVM.fact_evm_transfers
WHERE amount_usd > 1000000
```

### App-Specific Outputs
Can reference `outputs/chain_derived/<vm>/` models and add app-specific logic:

```sql
-- outputs/stablecoins/fact_stablecoin_supply.sql
SELECT 
    t.contract_address,
    c.chain,
    SUM(t.balance_native) AS total_supply
FROM {{ ref("agg_evm_address_balances") }} t
INNER JOIN {{ ref("dim_chains") }} c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE t.contract_address IN (SELECT address FROM dim_stablecoin_contracts)
GROUP BY t.contract_address, c.chain
```

---

## Required Components

### Chains Dimension Table (`dimensions/chains/`)

**Purpose**: Centralized chain metadata management via Type 2 SCD dimension table.

**Key Attributes:**
- `artemis_chain_id` - Immutable, deterministic chain identifier (used as PK/FK in fact tables)
- `vm_type` - VM type identifier (e.g., 'evm', 'movevm', 'hypercore')
- `chain` - Chain name (e.g., 'ethereum', 'base') - for human readability
- `legacy_chain_agnostic_id` - Legacy chain ID (e.g., 'eip155:1')
- `native_token_contract_address` - Synthetic native token address
- `native_token_symbol` - Native token symbol (e.g., 'ETH')
- `coingecko_id` - CoinGecko ID for pricing lookups

**Usage:**
- Bronze layer sources `artemis_chain_id` and `vm_type` from `dim_chains`
- Fact tables store `artemis_chain_id` as foreign key
- Join to `dim_chains` to get chain metadata (name, symbol, etc.)

**Workflow:**
1. Add chain to `dimensions/chains/seeds/chains_seed.csv`
2. Run `dbt seed --select chains_seed`
3. Run `dbt run --select +dim_chains`
4. Build chain-specific models (they reference `dim_chains`)

See [`dimensions/chains/README.md`](../dimensions/chains/README.md) for details.

### Incremental Filtering Macros

**Location**: `macros/utils/`

**Macros:**
- `hash_based_incremental_filter` - Pure change detection (checks if `(unique_key, hash)` exists)
- `date_based_incremental_filter` - Performance optimization (limits source data to last N days)
- `test_mode_filter` - Test mode support (limits to last 30 days when `test_mode=true`)
- `chain_aware_incremental_filter` - Chain-aware incremental for unified layer (new chains get full load)

**Pattern:**
```sql
-- Performance filter (on source data)
with raw_data as (
    select * from {{ ref("upstream") }}
    where {{ date_based_incremental_filter(date_column='block_date', lookback_days=3) }}
)

-- Change detection filter (on output)
where {{ hash_based_incremental_filter(unique_key_columns, hash_column='source_row_hash') }}
```

---

## Related Documentation

- [`evm/ethereum/README.md`](./evm/ethereum/README.md) - Ethereum implementation details
- [`evm/all/`](./evm/all/) - EVM-specific unified tables
- [`unified/README.md`](./unified/README.md) - Cross-VM unified tables (placeholders)
- [`outputs/chain_derived/evm/`](../outputs/chain_derived/evm/) - EVM outputs layer
- [`dimensions/chains/README.md`](../dimensions/chains/README.md) - Chains dimension table
- [`../TESTING_COMMANDS.md`](../TESTING_COMMANDS.md) - Testing guide
- [`../TESTING_GUIDE.md`](../TESTING_GUIDE.md) - Test mode usage

