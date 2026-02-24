# Legacy Ancillary Flow: Contract Discovery & Chain-Specific Dimensions

## Overview

This document describes how the legacy dbt project (`/Users/chris/Projects/dbt/models/staging/ethereum`) handled **contract discovery** and **ancillary dimension tables** for Ethereum-specific enrichment.

**Key Components:**
1. **Contract discovery macros** - Find contract deployments from traces
2. **Contract dimensions** - Store discovered contracts and metadata
3. **Chain-specific dimensions** - MEV builders, stablecoin metadata, wallet classifications
4. **Enriched fact tables** - Join core tables to dimensions for analytics

---

## 1. Contract Discovery System

### Purpose
Identify smart contract deployments to:
- Track contract creation metrics (contracts deployed, unique deployers)
- Build address labeling datasets
- Power analytics (DEX contracts, stablecoin contracts, MEV builders)

### Legacy Macros

#### `/Users/chris/Projects/dbt/macros/contracts/distinct_contract_addresses.sql`

**Purpose:** Extract unique contract addresses from CREATE/CREATE2 traces

**Logic:**
```sql
select
    min(block_timestamp) as block_timestamp,
    to_address as contract_address,
    min(type) as type  -- 'CREATE' or 'CREATE2'
from ETHEREUM_FLIPSIDE.fact_traces
where type in ('CREATE', 'CREATE2')
    and contract_address is not null  -- Failed deploys have null address
    {% if is_incremental() %}
        and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
group by contract_address
```

**Key Features:**
- Sources from Flipside `fact_traces` table
- Filters for CREATE and CREATE2 trace types
- Returns first deployment timestamp per contract
- Incremental: 3-day lookback
- Handles multiple chains via conditional logic (`if chain == 'ethereum'`, `elif chain == 'arbitrum'`, etc.)

**Special Cases:**
- **Stellar**: Uses stablecoin transfers to discover contracts (prefix 'C')
- **Sei**: Uses both EVM traces and Wasm events
- **TON**: Filters out wallet contracts (type not like '%wallet_v%')
- **Aptos**: Uses fact_events with event_address
- **Tron**: Uses Sonarx table with CreateSmartContract contract_type

#### `/Users/chris/Projects/dbt/macros/contracts/get_contract_deployments.sql`

**Purpose:** Aggregate contract deployment metrics by week

**Logic:**
```sql
select
    '{{chain}}' as chain,
    date_trunc(week, block_timestamp) as date,
    count(distinct from_address) as contract_deployers,
    count(*) as contracts_deployed
from ETHEREUM_FLIPSIDE.fact_traces
where type in ('CREATE', 'CREATE2')
    and trace_succeeded
    {% if is_incremental() %}
        and block_timestamp >= (select max(date) from {{ this }})
    {% endif %}
group by date
order by date desc
```

**Key Features:**
- Weekly aggregation
- Counts unique deployers (from_address)
- Counts total contracts deployed
- Only successful traces (`trace_succeeded = true`)
- Incremental: New weeks only

---

## 2. Legacy Ethereum Models Using Contract Discovery

### `fact_ethereum_contracts.sql`

**Location:** `/Users/chris/Projects/dbt/models/staging/ethereum/fact_ethereum_contracts.sql`

**Code:**
```sql
{{ config(materialized="incremental", unique_key="date", snowflake_warehouse='ETHEREUM') }}

{{get_contract_deployments("ethereum")}}
```

**Output Schema:**
| Column | Type | Description |
|--------|------|-------------|
| `chain` | VARCHAR | Always 'ethereum' |
| `date` | DATE | Week start date |
| `contract_deployers` | INTEGER | Unique deployer addresses |
| `contracts_deployed` | INTEGER | Total contracts deployed |

**Usage:**
- Powers weekly contract deployment metrics
- Used for ecosystem growth tracking
- Simple pass-through to macro

---

### `fact_ethereum_stablecoin_contracts.sql`

**Location:** `/Users/chris/Projects/dbt/models/staging/ethereum/fact_ethereum_stablecoin_contracts.sql`

**Purpose:** Static reference table of stablecoin contracts

**Code Pattern:**
```sql
{{ config(materialized="table") }}

select symbol, contract_address, num_decimals, coingecko_id, initial_supply
from (
    values
        ('USDC', '0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48', 6, 'usd-coin', 0),
        ('DAI', '0x6B175474E89094C44Da98b954EedeAC495271d0F', 18, 'dai', 0),
        ('USDT', '0xdAC17F958D2ee523a2206206994597C13D831ec7', 6, 'tether', 0),
        -- ... 70+ stablecoin contracts
) as results(symbol, contract_address, num_decimals, coingecko_id, initial_supply)
```

**Output Schema:**
| Column | Type | Description |
|--------|------|-------------|
| `symbol` | VARCHAR | Token symbol (USDC, DAI, etc.) |
| `contract_address` | VARCHAR | Contract address |
| `num_decimals` | INTEGER | Token decimals |
| `coingecko_id` | VARCHAR | CoinGecko ID for pricing |
| `initial_supply` | INTEGER | Initial supply (0 for most) |

**Usage:**
- Filter stablecoin transfers
- Join to transfers for stablecoin-specific analytics
- Powers stablecoin metrics dashboards
- Referenced by `fact_ethereum_stablecoin_transfers.sql`

**Key Characteristics:**
- **Static data** (no incremental logic)
- **Manually maintained** (add new stablecoins via VALUES)
- **Chain-specific** (Ethereum only, other chains have similar tables)
- Contains 70+ stablecoins including: USDC, USDT, DAI, BUSD, USDe, PYUSD, EURC, FRAX, etc.

---

## 3. Builder Tags Dimension

### `dim_builder_contracts_tagged.sql`

**Location:** `/Users/chris/Projects/dbt/models/dimensions/contracts/dim_builder_contracts_tagged.sql`

**Purpose:** MEV builder address labels for block enrichment

**Code:**
```sql
{{ config(materialized="table") }}

select name, address, censors, entity, category, 'ethereum' as chain
from (
    values
        ('rsync-builder', '0x1f9090aaE28b8a3dCeaDf281B0F12828e676c326', 'Censoring', 'rsync-builder', 'MEV Builder'),
        ('Flashbots: Builder', '0xDAFEA492D9c6733ae3d56b7Ed1ADB60692c98Bc5', 'Censoring', 'Flashbots', 'MEV Builder'),
        ('Eden Network: Builder', '0xAAB27b150451726EC7738aa1d0A94505c8729bd1', 'Censoring', 'Eden Network', 'MEV Builder'),
        ('beaverbuild', '0x95222290DD7278Aa3Ddd389Cc1E1d165CC4BAfe5', 'Semi-Censoring', 'beaverbuild', 'MEV Builder'),
        ('builder0x69', '0x690b9a9e9aa1c9db991c7721a92d351db4fac990', 'Semi-Censoring', 'builder0x69', 'MEV Builder')
) as t(name, address, censors, entity, category)
```

**Output Schema:**
| Column | Type | Description |
|--------|------|-------------|
| `name` | VARCHAR | Builder name |
| `address` | VARCHAR | Builder fee recipient address |
| `censors` | VARCHAR | 'Censoring', 'Semi-Censoring', or NULL |
| `entity` | VARCHAR | Entity name |
| `category` | VARCHAR | Always 'MEV Builder' |
| `chain` | VARCHAR | Always 'ethereum' |

**Usage:**
Used by `fact_ethereum_blocks.sql` to enrich blocks with builder metadata.

---

## 4. Enriched Block Table Pattern

### `fact_ethereum_blocks.sql`

**Location:** `/Users/chris/Projects/dbt/models/staging/ethereum/fact_ethereum_blocks.sql`

**Purpose:** Enrich blocks with MEV builder metadata

**Code:**
```sql
{{ config(materialized="incremental", unique_key="block_number") }}

with tagged_ethereum_blocks as (
    select
        block_number,
        block_timestamp,
        gas_used * base_fee_per_gas as block_burn,
        block_hash AS hash,
        -- Builder enrichment via LEFT JOIN
        case when t2.name is null then 'Unknown' else t2.name end as builder_name,
        case when t2.censors is null then 'Non-Censoring' else t2.censors end as censors,
        case when t2.entity is null then 'Unknown' else t2.entity end as entity,
        case when t2.category is null then 'Block Proposer' else t2.category end as category,
        -- Standard block fields
        difficulty, extra_data, gas_limit, gas_used, miner as builder, network,
        nonce, parent_hash, receipts_root, sha3_uncles, size, tx_count,
        uncle_blocks, withdrawals, withdrawals_root
    from {{ source('ETHEREUM_FLIPSIDE', 'fact_blocks') }} t1
    left join {{ ref("dim_builder_contracts_tagged") }} t2
        on lower(t1.miner) = lower(t2.address)
)

select
    block_number, block_timestamp, block_burn, builder_name, 'ethereum' as chain,
    censors, entity, category, difficulty, extra_data, fact_blocks_id, gas_limit, gas_used,
    hash, builder, network, nonce, parent_hash, receipts_root, sha3_uncles, size,
    tx_count, uncle_blocks, withdrawals, withdrawals_root
from tagged_ethereum_blocks
{% if is_incremental() %}
    where block_timestamp >= (select max(block_timestamp) from {{ this }})
{% endif %}
```

**Key Features:**
- **LEFT JOIN** to builder tags (preserves all blocks)
- **Case statements** for default values when builder unknown
- **Address normalization** via `lower()` for join
- **Adds 4 enrichment columns**: `builder_name`, `censors`, `entity`, `category`

**Output Schema Additions:**
| Column | Type | Description | Default if Unknown |
|--------|------|-------------|-------------------|
| `builder_name` | VARCHAR | MEV builder name | 'Unknown' |
| `censors` | VARCHAR | Censorship status | 'Non-Censoring' |
| `entity` | VARCHAR | Builder entity | 'Unknown' |
| `category` | VARCHAR | Builder type | 'Block Proposer' |

---

## 5. Address Labeling System

### `dim_all_addresses_labeled_silver.sql`

**Location:** `/Users/chris/Projects/dbt/models/dimensions/labeling/dim_all_addresses_labeled_silver.sql`

**Purpose:** Centralized address labeling (contracts, EOAs, protocols, bridges, etc.)

**Usage:**
Referenced by `fact_ethereum_transactions_v2.sql` to classify transaction `to_address`:

```sql
from {{ ref("dim_all_addresses_labeled_silver") }} as contract
```

**Use Cases:**
- Label known DEX contracts (Uniswap, Curve, etc.)
- Label bridge contracts
- Label protocol contracts (Aave, Compound, etc.)
- Label CEX deposit addresses
- Label known bots/MEV searchers

---

## 6. Other Ethereum-Specific Dimensions

### Wallet Classifications

| Dimension | Purpose |
|-----------|---------|
| `dim_ethereum_wallet_v2` | Wallet type classification (DeFi user, trader, holder, etc.) |
| `dim_ethereum_wallets_dex_trade` | Wallets that have traded on DEXes |
| `dim_ethereum_wallets_stablecoin_metrics` | Wallets with stablecoin activity |
| `dim_ethereum_wallets_fundamental_metrics_v2` | Wallet behavior metrics |
| `dim_ethereum_bots` | Known bot addresses |
| `dim_ethereum_current_balances` | Latest balance per address |

---

## 7. Legacy Flow Architecture

### Data Flow

```
┌─────────────────────────────────────────────────────┐
│ FLIPSIDE SOURCES                                    │
│ - fact_traces (contract deployments)                │
│ - fact_blocks (block data)                          │
│ - fact_transactions (tx data)                       │
└─────────────────────────────────────────────────────┘
                    │
                    ↓
┌─────────────────────────────────────────────────────┐
│ CONTRACT DISCOVERY MACROS                           │
│ - distinct_contract_addresses: Extract contracts    │
│ - get_contract_deployments: Aggregate metrics       │
└─────────────────────────────────────────────────────┘
                    │
                    ↓
┌─────────────────────────────────────────────────────┐
│ ANCILLARY DIMENSIONS (Static + Discovered)          │
│ - dim_builder_contracts_tagged (static VALUES)      │
│ - fact_ethereum_stablecoin_contracts (static)       │
│ - dim_all_addresses_labeled_silver (combined)       │
└─────────────────────────────────────────────────────┘
                    │
                    ↓
┌─────────────────────────────────────────────────────┐
│ ENRICHED FACT TABLES                                │
│ - fact_ethereum_blocks (+ builder metadata)         │
│ - fact_ethereum_transactions (+ contract labels)    │
│ - fact_ethereum_contracts (deployment metrics)      │
└─────────────────────────────────────────────────────┘
```

### Layer Responsibilities

| Layer | Responsibility | Example |
|-------|---------------|---------|
| **Macros** | Discover contracts from traces | `distinct_contract_addresses('ethereum')` |
| **Dimensions** | Store metadata (static or discovered) | `dim_builder_contracts_tagged` |
| **Fact Tables** | Join base data to dimensions | `fact_ethereum_blocks LEFT JOIN dim_builder_contracts_tagged` |

---

## 8. Key Patterns

### Pattern 1: Static VALUES Dimension
**Used for:** Small, manually-maintained reference data
**Example:** MEV builders, stablecoin contracts, bot addresses

```sql
{{ config(materialized="table") }}

select name, address, metadata_columns
from (values
    ('Entity1', '0xabc...', 'metadata1'),
    ('Entity2', '0xdef...', 'metadata2')
) as t(name, address, metadata_columns)
```

### Pattern 2: Discovered Dimension (via Macro)
**Used for:** Contract deployments discovered from blockchain data
**Example:** All deployed contracts

```sql
{{ config(materialized="incremental", unique_key="contract_address") }}

{{ distinct_contract_addresses('ethereum') }}
```

### Pattern 3: Enriched Fact Table
**Used for:** Adding metadata to core blockchain tables
**Example:** Blocks with builder tags

```sql
{{ config(materialized="incremental", unique_key="primary_key") }}

select
    base.*,
    coalesce(dim.label, 'Unknown') as label_column
from {{ source('FLIPSIDE', 'base_table') }} base
left join {{ ref('dimension_table') }} dim
    on lower(base.address) = lower(dim.address)
```

---

## 9. Limitations of Legacy Approach

### 1. No Layer Separation
- **Issue:** Enrichment happens in staging layer
- **Impact:** Core blockchain data mixed with analytics logic

### 2. Chain-Specific Duplication
- **Issue:** Each chain has its own stablecoin_contracts table
- **Impact:** Same USDC contract listed in ethereum, arbitrum, optimism tables

### 3. Static Maintenance Burden
- **Issue:** VALUES tables require manual updates
- **Impact:** New stablecoins/builders require code changes

### 4. No Cross-Chain Pattern
- **Issue:** Builder tags only apply to Ethereum
- **Impact:** Can't reuse pattern for other chains easily

### 5. Address Normalization in Joins
- **Issue:** `lower()` function called in every join
- **Impact:** Performance penalty (can't use indexes)

---

## 10. What to Preserve from Legacy

### ✅ Keep These Patterns:

1. **Contract discovery from traces** - Core functionality
2. **Static VALUES for small reference data** - Simple and effective
3. **LEFT JOIN enrichment pattern** - Preserves all records
4. **COALESCE for default values** - Handles unknown entities gracefully
5. **Incremental contract discovery** - Efficient for new contracts

### ✅ Improved in NextGen:

1. **✅ Builder enrichment in Bronze layer** (flows through all layers, not just OUTPUT)
2. **✅ Chain-agnostic via `artemis_chain_id`** (ready for multi-chain expansion)
3. **✅ Addresses normalized in Bronze** (no `lower()` in joins, better performance)
4. **✅ Contract discovery as simple model** (no macro abstraction needed)
5. **✅ dbt seeds for static data** (builder tags in CSV, easily maintainable)
6. **✅ Simple SQL for contract discovery** (query `fact_evm_traces` directly, no macro)

---

## Related Files

**Legacy Project:**
- `/Users/chris/Projects/dbt/macros/contracts/distinct_contract_addresses.sql`
- `/Users/chris/Projects/dbt/macros/contracts/get_contract_deployments.sql`
- `/Users/chris/Projects/dbt/models/staging/ethereum/fact_ethereum_contracts.sql`
- `/Users/chris/Projects/dbt/models/staging/ethereum/fact_ethereum_stablecoin_contracts.sql`
- `/Users/chris/Projects/dbt/models/staging/ethereum/fact_ethereum_blocks.sql`
- `/Users/chris/Projects/dbt/models/dimensions/contracts/dim_builder_contracts_tagged.sql`
- `/Users/chris/Projects/dbt/models/dimensions/labeling/dim_all_addresses_labeled_silver.sql`

**NextGen Project:**
- `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/ethereum/ancillary/dim_ethereum_contract_addresses.sql` (simple model, no macro)
- `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/ethereum/seeds/ethereum_builder_tags.csv` (seed file, enriched in Bronze)
- `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_blocks.sql` (builder enrichment)

---

## NextGen Implementation Status

### ✅ Builder Tags: **IMPLEMENTED**

**Approach:** Seed file + Bronze enrichment (flows through all layers)

**Files:**
- Seed: `nextgen_dbt/models/chains/evm/ethereum/seeds/ethereum_builder_tags.csv`
- Enrichment: `nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_blocks.sql`
- Columns: `builder_name`, `builder_censors`, `builder_entity`, `builder_category`

**Benefits:**
- Enrichment available in all downstream models (Bronze → Silver → Gold → Unified → Core)
- Chain-specific (other chains can add their own seeds)
- Maintainable (update CSV instead of SQL VALUES)
- Future-proof (can migrate to `dim_contracts` with `is_builder_contract=true`)

### 🔴 Contract Discovery: **PENDING**

**Approach:** Simple SQL model querying `fact_evm_traces` directly (no macro needed)

**File:** `nextgen_dbt/models/chains/evm/ethereum/ancillary/dim_ethereum_contract_addresses.sql`

**Pattern:**
```sql
select
    min(block_timestamp) as block_timestamp,
    to_address as contract_address,
    artemis_chain_id,
    min(type) as deployment_type
from {{ ref("fact_evm_traces") }}
where type in ('CREATE', 'CREATE2')
    and to_address is not null
    and artemis_chain_id = (select artemis_chain_id from {{ ref("gold_chains_metadata") }} where chain = 'ethereum')
{% if is_incremental() %}
    and block_date >= dateadd(day, -3, current_date())
{% endif %}
group by contract_address, artemis_chain_id
```

**Key Differences from Legacy:**
- ✅ Sources from unified `fact_evm_traces` (not Flipside directly)
- ✅ Simple SQL model (no macro abstraction needed)
- ✅ Chain-aware via `artemis_chain_id` filter
- ✅ Uses `block_date` for incremental filtering (optimized)

**Note:** The `contract_discovery.sql` macro is **not needed** - simple model is cleaner and more maintainable.

---

## Next Steps

See `NEXTGEN_ANCILLARY_IMPLEMENTATION.md` for implementation plan to bring contract discovery and ancillary dimensions into the NextGen architecture.
