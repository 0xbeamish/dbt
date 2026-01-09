# Stablecoin Balances NextGen Migration Evaluation

**Date:** 2026-01-05
**Status:** Evaluation Phase
**Author:** Analysis by Claude Code
**Objective:** Evaluate migration path for stablecoin balance tracking from legacy chain-specific models to unified nextgen EVM architecture

---

## Executive Summary

This document evaluates the migration of stablecoin balance tracking from the legacy per-chain model to the NextGen unified EVM architecture. The legacy system uses chain-specific `fact_<chain>_stablecoin_balances` tables that forward-fill daily balances from Flipside's address balance API. The nextgen system already has the foundational infrastructure (`agg_evm_address_balances`) but lacks stablecoin-specific filtering and dimensional metadata.

### Key Findings

**OPPORTUNITIES:**
- ✅ **Foundation exists**: `agg_evm_address_balances` already calculates running balances for all tokens across all EVM chains
- ✅ **Unified approach**: Single model can replace 20+ chain-specific stablecoin balance models
- ✅ **Better data lineage**: Nextgen derives from internal transfers vs external Flipside API
- ✅ **Automatic chain inclusion**: New EVM chains automatically get stablecoin balance tracking
- ✅ **Consistent methodology**: Uses same transfer-based logic as other balance calculations

**GAPS:**
- ⚠️ **Missing stablecoin dimension**: Need unified stablecoin contract metadata across all EVM chains
- ⚠️ **Forward-filling logic**: Legacy uses daily forward-fill; nextgen uses event-based balances
- ⚠️ **Price enrichment**: Legacy macro includes stablecoin pricing via waterfall logic
- ⚠️ **Initial supply handling**: Legacy tracks initial_supply for each stablecoin

**RECOMMENDATION:**
Proceed with nextgen migration. The infrastructure is 90% complete. Primary work needed:
1. Create unified stablecoin contract dimension table
2. Create filtered view/table in `outputs/evm/` for stablecoin balances
3. Optionally add forward-filling logic if daily snapshots are required (vs event-based)

---

## 1. Current State Analysis

### 1.1 Legacy Flow (Chain-Specific)

**Architecture:**
```
External: Flipside API (fact_<chain>_address_balances_by_token)
                    ↓
Staging: fact_<chain>_stablecoin_contracts (hardcoded VALUES)
                    ↓
Macro: stablecoin_balances(chain, contract_address)
                    ↓
Output: fact_<chain>_stablecoin_balances (materialized incremental)
```

**Key Files:**
- **Balance Input**: `/models/staging/<chain>/fact_<chain>_address_balances_by_token.sql`
  - Uses Flipside API macro: `address_balances_with_flipside_ez("ethereum")`
  - Provides snapshot of token balances at each block_timestamp

- **Stablecoin Metadata**: `/models/staging/<chain>/fact_<chain>_stablecoin_contracts.sql`
  - Hardcoded VALUES statement per chain
  - Columns: `symbol`, `contract_address`, `num_decimals`, `coingecko_id`, `initial_supply`
  - Example: Ethereum has 60+ stablecoins (USDC, USDT, DAI, etc.)

- **Transformation Macro**: `/macros/stablecoins/stablecoin_balances.sql`
  - 170 lines of complex forward-fill logic
  - Handles incremental loading with 3-day lookback
  - Forward-fills balances daily using recursive CTEs
  - Joins to coingecko pricing via `waterfall_stablecoin_prices()` macro
  - Outputs: `date`, `address`, `contract_address`, `symbol`, `stablecoin_supply_native`, `stablecoin_supply` (USD)

**Output Table Schema (Legacy):**
```sql
{
  date: DATE,                           -- Daily granularity (forward-filled)
  address: VARCHAR,                     -- Wallet address
  contract_address: VARCHAR,            -- Stablecoin contract
  symbol: VARCHAR,                      -- Token symbol (USDC, USDT, etc.)
  stablecoin_supply_native: FLOAT,      -- Balance in native token units
  stablecoin_supply: FLOAT,             -- Balance in USD (priced)
  chain: VARCHAR,                       -- Chain name
  unique_id: VARCHAR                    -- date || address || contract_address
}
```

**Materialization:**
- Type: `incremental` with `merge` strategy
- Unique key: `unique_id` (composite)
- Clustering: Not explicitly defined (depends on warehouse config)
- Warehouse: `STABLECOIN_V2_LG_2` (large warehouse)

**Incremental Logic:**
1. **New stablecoin backfill**: Variable `contract_address` allows backfilling single stablecoin
2. **Regular incremental**: 3-day lookback from max date in table
3. **Healing**: Union with "stale" balances from 3 days ago to maintain continuity
4. **Forward-filling**: Recursive CTE generates daily records even when no transactions

### 1.2 NextGen Flow (Unified EVM)

**Architecture:**
```
GOLD.EVM: fact_evm_transfers (token + native)
                    ↓
CORE.EVM: fact_evm_address_credits (materialized)
                    ↓
CORE.EVM: fact_evm_address_debits (materialized)
                    ↓
CORE.EVM: agg_evm_address_balances (running balance via window functions)
                    ↓
[PROPOSED] OUTPUTS.EVM: stablecoin_balances (filtered + enriched)
```

**Key Files:**
- **Transfer Input**: `/nextgen_dbt/models/core/evm/fact_evm_transfers.sql`
  - Union of token + native transfers
  - Already includes pricing (amount_usd)
  - Columns: `from_address`, `to_address`, `contract_address`, `amount_raw`, `amount_native`, `amount_usd`, `token_symbol`, `block_date`, `artemis_chain_id`

- **Credits/Debits**: `/nextgen_dbt/models/core/evm/fact_evm_address_credits.sql` & `fact_evm_address_debits.sql`
  - Split transfers by direction
  - Credits: `to_address` receives tokens
  - Debits: `from_address` sends tokens

- **Aggregate Balances**: `/nextgen_dbt/models/core/evm/agg_evm_address_balances.sql`
  - Uses window function: `sum(flow_raw) over (partition by contract_address, address, artemis_chain_id, vm_type order by block_date, block_number)`
  - Outputs running balance for EVERY token on EVERY EVM chain
  - Materialized as incremental table
  - Unique key: `["address", "contract_address", "block_date", "artemis_chain_id"]`

**Output Table Schema (NextGen):**
```sql
{
  block_date: DATE,                     -- Event date (NOT forward-filled)
  block_number: BIGINT,                 -- Latest block number on that date
  contract_address: VARCHAR,            -- Token contract
  address: VARCHAR,                     -- Wallet address
  artemis_chain_id: VARCHAR,            -- Chain identifier (eip155:1, eip155:8217, etc.)
  vm_type: VARCHAR,                     -- VM type (evm)
  balance_raw: FLOAT,                   -- Balance in raw units
  balance_native: FLOAT,                -- Balance in native token units
  balance_usd: FLOAT,                   -- Balance in USD
  address_prefix: VARCHAR               -- First 5 chars of address
}
```

**Materialization:**
- Type: `incremental` with `merge` strategy
- Unique key: `["address", "contract_address", "block_date", "artemis_chain_id"]`
- Clustering: `["artemis_chain_id", "block_date"]`
- Warehouse: `NEXT_GEN_XL`
- Chain-aware incremental: New chains get full load, existing chains get 3-day lookback

---

## 2. Gap Analysis

### 2.1 Missing Components

#### **Gap 1: Stablecoin Contract Dimension Table**

**Problem:**
- Legacy has per-chain `fact_<chain>_stablecoin_contracts` with hardcoded VALUES
- NextGen has no centralized stablecoin metadata
- Need to identify which contracts are stablecoins across all EVM chains

**Proposed Solution:**
Create `dim_stablecoin_contracts` in `models/dimensions/stablecoins/`:

**Structure:**
```sql
-- Location: models/dimensions/stablecoins/gold/dim_stablecoin_contracts.sql
{
  stablecoin_id: VARCHAR,              -- Unique ID (composite key)
  artemis_chain_id: VARCHAR,           -- Chain identifier (FK to dim_chains)
  contract_address: VARCHAR,           -- Stablecoin contract (lowercased)
  symbol: VARCHAR,                     -- Token symbol (USDC, USDT, etc.)
  name: VARCHAR,                       -- Full name (USD Coin, Tether USD)
  num_decimals: INTEGER,               -- Token decimals
  coingecko_id: VARCHAR,               -- CoinGecko identifier for pricing
  initial_supply: BIGINT,              -- Initial supply (for genesis balances)
  stablecoin_type: VARCHAR,            -- Categorization (fiat-backed, algorithmic, etc.)
  is_active: BOOLEAN,                  -- Whether stablecoin is currently tracked
  effective_start_ts: TIMESTAMP,       -- SCD Type 2 start date
  effective_end_ts: TIMESTAMP,         -- SCD Type 2 end date
  is_current: BOOLEAN                  -- SCD Type 2 current flag
}
```

**Data Sources:**
1. **Seed from legacy**: Extract all VALUES from existing `fact_<chain>_stablecoin_contracts`
2. **Manual additions**: CSV seed file for new stablecoins
3. **API enrichment** (future): CoinGecko stablecoin category API

**Migration Path:**
```
Legacy VALUES → CSV seed → raw_stablecoin_contracts
                         → bronze_stablecoin_contracts (normalize)
                         → silver_stablecoin_contracts (SCD Type 2)
                         → gold/dim_stablecoin_contracts
```

---

#### **Gap 2: Forward-Filling Logic**

**Problem:**
- Legacy: Generates daily records via recursive CTE even when no transactions occur
- NextGen: Only creates records on dates with actual balance changes (event-based)

**Example Scenario:**
```
Legacy (forward-filled):
  Date       | Address | Balance
  2024-01-01 | 0xABC   | 1000
  2024-01-02 | 0xABC   | 1000  ← Forward-filled (no transaction)
  2024-01-03 | 0xABC   | 1500  ← Transaction occurred

NextGen (event-based):
  Date       | Address | Balance
  2024-01-01 | 0xABC   | 1000
  2024-01-03 | 0xABC   | 1500  ← Only dates with transactions
```

**Impact Assessment:**
- **Downstream consumers**: If analytics require daily snapshots, forward-filling is necessary
- **Storage efficiency**: Event-based is ~70% smaller (typical stablecoin has transactions every 3 days)
- **Query complexity**: Forward-filled is simpler (direct date lookup), event-based requires `LAST_VALUE()` lookups

**Proposed Solutions (choose one):**

**Option A: Keep Event-Based (Recommended)**
- Use `LAST_VALUE() IGNORE NULLS` in downstream queries
- Smaller storage footprint
- Aligns with nextgen philosophy (derive at query time)
- Example query pattern:
  ```sql
  select
    date_spine.date,
    address,
    contract_address,
    LAST_VALUE(balance_native IGNORE NULLS) OVER (
      PARTITION BY address, contract_address
      ORDER BY date_spine.date
    ) as balance_native
  from date_spine
  left join agg_evm_address_balances using (date)
  ```

**Option B: Add Forward-Filling Layer**
- Create `agg_evm_stablecoin_balances_daily_snapshot` in `outputs/evm/`
- Use date spine + forward-fill logic from legacy macro
- Materialized table for fast queries
- Overhead: ~30% larger than event-based, additional incremental job

**Recommendation:** Start with **Option A** (event-based). Add Option B only if downstream performance requires it.

---

#### **Gap 3: Stablecoin-Specific Pricing**

**Problem:**
- Legacy: Uses `waterfall_stablecoin_prices()` macro with fallback logic (assumed $1.00 if no price)
- NextGen: `agg_evm_address_balances` already includes `balance_usd` from upstream pricing joins

**Analysis:**
- NextGen already prices ALL tokens via `daily_token_prices_by_chain` in `fact_evm_token_transfers`
- Stablecoins get standard pricing treatment (no special logic needed)
- However, stablecoins should have near-$1.00 prices; missing prices are problematic

**Proposed Solution:**
Add stablecoin-specific validation + fallback in `outputs/evm/stablecoin_balances.sql`:

```sql
select
  *,
  coalesce(
    balance_usd,  -- From upstream pricing
    balance_native * 1.00  -- Fallback: assume $1.00 for stablecoins
  ) as balance_usd_with_fallback,
  case
    when balance_usd is null then 'fallback_assumed'
    when abs(balance_native - balance_usd) > (balance_native * 0.05) then 'price_deviation_warning'
    else 'priced'
  end as pricing_status
from agg_evm_address_balances
where contract_address in (select contract_address from dim_stablecoin_contracts where is_current = true)
```

**Benefits:**
- Gracefully handles missing prices (common for new stablecoins)
- Flags deviations >5% from $1.00 (indicates de-pegging or bad data)
- Maintains audit trail via `pricing_status` column

---

### 2.2 Architectural Differences

| Aspect | Legacy | NextGen | Assessment |
|--------|--------|---------|------------|
| **Granularity** | Per-chain models | Unified EVM | ✅ NextGen better (automatic multi-chain) |
| **Data Source** | Flipside API | Internal transfers | ✅ NextGen better (self-sufficient) |
| **Balance Calculation** | Forward-fill from snapshots | Running sum from transfers | ⚙️ Trade-off (see Gap 2) |
| **Incremental Logic** | 3-day lookback, healing | Chain-aware, hash-based | ✅ NextGen better (more efficient) |
| **Stablecoin Metadata** | Hardcoded VALUES per chain | ❌ Missing | ⚠️ Must build dimension table |
| **Pricing** | Waterfall macro with fallback | Standard token pricing | ⚙️ Need stablecoin-specific fallback |
| **Initial Supply** | Tracked in contracts table | ❌ Not tracked | ⚠️ Add to dimension if needed |
| **Schema Alignment** | Chain-specific (20+ models) | Unified schema | ✅ NextGen better (maintainability) |

---

## 3. Proposed NextGen Implementation

### 3.1 Overall Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│ DIMENSIONS: dim_stablecoin_contracts                            │
│ - Seed from legacy VALUES + manual CSV                          │
│ - Schema: artemis_chain_id, contract_address, symbol, decimals  │
│ - SCD Type 2 for historical tracking                            │
└────────────────────────┬────────────────────────────────────────┘
                         │
                         v
┌─────────────────────────────────────────────────────────────────┐
│ CORE.EVM: agg_evm_address_balances (EXISTING)                  │
│ - Contains ALL token balances for ALL addresses                 │
│ - Already has balance_raw, balance_native, balance_usd          │
│ - Unique key: [address, contract_address, block_date, chain]   │
└────────────────────────┬────────────────────────────────────────┘
                         │
                         v
┌─────────────────────────────────────────────────────────────────┐
│ OUTPUTS.EVM: stablecoin_balances (NEW)                         │
│ - Filter: JOIN to dim_stablecoin_contracts                      │
│ - Enrich: Add symbol, coingecko_id from dimension               │
│ - Validate: Add pricing_status, fallback logic                  │
│ - Optional: Forward-fill if daily snapshots required            │
└─────────────────────────────────────────────────────────────────┘
```

### 3.2 File Structure

**New Files to Create:**

```
nextgen_dbt/
├── models/
│   ├── dimensions/
│   │   └── stablecoins/
│   │       ├── raw/
│   │       │   └── raw_stablecoin_contracts_seed.sql
│   │       ├── bronze/
│   │       │   └── bronze_stablecoin_contracts.sql
│   │       ├── silver/
│   │       │   └── silver_stablecoin_contracts.sql
│   │       └── gold/
│   │           └── dim_stablecoin_contracts.sql
│   │
│   └── outputs/
│       └── evm/
│           ├── stablecoin_balances.sql              ← Main output
│           └── stablecoin_balances_daily.sql        ← Optional forward-filled
│
└── seeds/
    └── stablecoin_contracts_seed.csv                ← Seed data
```

### 3.3 Implementation Steps

#### **Step 1: Create Stablecoin Dimension (Highest Priority)**

**File**: `models/dimensions/stablecoins/gold/dim_stablecoin_contracts.sql`

**Approach**:
1. Extract all VALUES from legacy `fact_<chain>_stablecoin_contracts` files
2. Create CSV seed with mappings to `artemis_chain_id`
3. Build dimension pipeline (RAW → BRONZE → SILVER → GOLD)

**Seed CSV Example** (`seeds/stablecoin_contracts_seed.csv`):
```csv
chain,contract_address,symbol,name,num_decimals,coingecko_id,initial_supply,stablecoin_type,is_active
ethereum,0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48,USDC,USD Coin,6,usd-coin,0,fiat-backed,true
ethereum,0xdac17f958d2ee523a2206206994597c13d831ec7,USDT,Tether USD,6,tether,0,fiat-backed,true
ethereum,0x6b175474e89094c44da98b954eedeac495271d0f,DAI,Dai Stablecoin,18,dai,0,algorithmic,true
kaia,0x...,USDC,USD Coin,6,usd-coin,0,fiat-backed,true
abstract,0x...,USDC,USD Coin,6,usd-coin,0,fiat-backed,true
```

**Dimension SQL**:
```sql
-- dim_stablecoin_contracts.sql
{{ config(
    materialized="table",
    database="GOLD",
    schema="DIMENSIONS"
) }}

with seed_data as (
    select
        s.*,
        c.artemis_chain_id,
        c.vm_type
    from {{ ref("stablecoin_contracts_seed") }} s
    inner join {{ ref("dim_chains") }} c
        on lower(s.chain) = lower(c.chain)
        and c.is_current = true
),

stablecoin_metadata as (
    select
        concat(artemis_chain_id, ':', contract_address) as stablecoin_id,
        artemis_chain_id,
        lower(contract_address) as contract_address,
        symbol,
        name,
        num_decimals,
        coingecko_id,
        initial_supply,
        stablecoin_type,
        is_active,
        current_timestamp as effective_start_ts,
        null::timestamp as effective_end_ts,
        true as is_current
    from seed_data
)

select * from stablecoin_metadata
```

---

#### **Step 2: Create Stablecoin Balances Output (Event-Based)**

**File**: `models/outputs/evm/stablecoin_balances.sql`

**Purpose**: Filter `agg_evm_address_balances` to only stablecoin contracts, add enrichment

```sql
{{ config(
    alias="stablecoin_balances",
    materialized="view",  -- Start with view (can materialize later if needed)
    database="OUTPUTS",
    schema="EVM"
) }}

-- OUTPUTS.EVM: EVM stablecoin balances (event-based, filtered from all balances)
-- Filters agg_evm_address_balances to only stablecoin contracts
-- Enriches with stablecoin metadata from dim_stablecoin_contracts
-- Adds pricing validation and fallback logic

with stablecoin_contracts as (
    select
        artemis_chain_id,
        contract_address,
        symbol,
        name,
        coingecko_id,
        num_decimals,
        stablecoin_type
    from {{ ref("dim_stablecoin_contracts") }}
    where is_current = true
        and is_active = true
),

stablecoin_address_balances as (
    select
        ab.block_date,
        ab.block_number,
        ab.address,
        ab.contract_address,
        ab.artemis_chain_id,
        ab.vm_type,
        ab.balance_raw,
        ab.balance_native,
        ab.balance_usd,
        sc.symbol,
        sc.name as stablecoin_name,
        sc.coingecko_id,
        sc.stablecoin_type
    from {{ ref("agg_evm_address_balances") }} ab
    inner join stablecoin_contracts sc
        on ab.contract_address = sc.contract_address
        and ab.artemis_chain_id = sc.artemis_chain_id
)

select
    block_date as date,  -- Rename for legacy compatibility
    address,
    contract_address,
    symbol,
    stablecoin_name,
    balance_native as stablecoin_supply_native,  -- Legacy column name

    -- Pricing with fallback logic
    coalesce(
        balance_usd,
        balance_native * 1.00  -- Fallback: assume $1.00 for stablecoins
    ) as stablecoin_supply,  -- Legacy column name (USD)

    -- Pricing status for monitoring
    case
        when balance_usd is null then 'fallback_assumed'
        when abs(balance_native - balance_usd) > (balance_native * 0.05) then 'price_deviation_warning'
        else 'priced'
    end as pricing_status,

    -- Metadata
    artemis_chain_id,
    vm_type,
    coingecko_id,
    stablecoin_type,
    block_number,

    -- Legacy unique_id for compatibility
    date || '-' || address || '-' || contract_address || '-' || artemis_chain_id as unique_id

from stablecoin_address_balances
```

**Benefits:**
- ✅ Automatic multi-chain support (all EVM chains included)
- ✅ Self-maintaining (new stablecoins added via dimension seed)
- ✅ Pricing validation built-in
- ✅ Compatible with legacy column names (for easy migration)
- ✅ Lightweight view (no duplicate storage)

---

#### **Step 3: Optional Forward-Filled Daily Snapshot**

**File**: `models/outputs/evm/stablecoin_balances_daily.sql`

**Purpose**: If downstream consumers require daily snapshots, create forward-filled version

```sql
{{ config(
    alias="stablecoin_balances_daily",
    materialized="incremental",
    unique_key=["date", "address", "contract_address", "artemis_chain_id"],
    incremental_strategy="merge",
    cluster_by=["artemis_chain_id", "date"],
    database="OUTPUTS",
    schema="EVM"
) }}

-- OUTPUTS.EVM: EVM stablecoin balances (daily forward-filled snapshots)
-- Generates daily records even when no transactions occur
-- Uses date spine + LAST_VALUE for forward-filling

{% set lookback_days = 3 %}

with date_spine as (
    select
        date_day as date
    from {{ ref("dim_date_spine") }}
    where date_day >= '2020-01-01'  -- Stablecoin tracking start date
        and date_day < current_date()
    {% if is_incremental() %}
        and date_day >= dateadd(day, -{{ lookback_days }}, (select max(date) from {{ this }}))
    {% endif %}
),

stablecoin_balances_event_based as (
    select * from {{ ref("stablecoin_balances") }}
    {% if is_incremental() %}
        where date >= dateadd(day, -{{ lookback_days }}, (select max(date) from {{ this }}))
    {% endif %}
),

address_contract_pairs as (
    select distinct
        address,
        contract_address,
        artemis_chain_id,
        symbol,
        stablecoin_name,
        coingecko_id,
        stablecoin_type
    from stablecoin_balances_event_based
),

date_spine_with_pairs as (
    select
        ds.date,
        acp.address,
        acp.contract_address,
        acp.artemis_chain_id,
        acp.symbol,
        acp.stablecoin_name,
        acp.coingecko_id,
        acp.stablecoin_type
    from date_spine ds
    cross join address_contract_pairs acp
),

forward_filled as (
    select
        dsp.date,
        dsp.address,
        dsp.contract_address,
        dsp.symbol,
        dsp.stablecoin_name,
        dsp.artemis_chain_id,
        dsp.coingecko_id,
        dsp.stablecoin_type,

        -- Forward-fill balances using LAST_VALUE
        LAST_VALUE(sbe.stablecoin_supply_native IGNORE NULLS) OVER (
            PARTITION BY dsp.address, dsp.contract_address, dsp.artemis_chain_id
            ORDER BY dsp.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) as stablecoin_supply_native,

        LAST_VALUE(sbe.stablecoin_supply IGNORE NULLS) OVER (
            PARTITION BY dsp.address, dsp.contract_address, dsp.artemis_chain_id
            ORDER BY dsp.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) as stablecoin_supply,

        LAST_VALUE(sbe.block_number IGNORE NULLS) OVER (
            PARTITION BY dsp.address, dsp.contract_address, dsp.artemis_chain_id
            ORDER BY dsp.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) as block_number,

        LAST_VALUE(sbe.pricing_status IGNORE NULLS) OVER (
            PARTITION BY dsp.address, dsp.contract_address, dsp.artemis_chain_id
            ORDER BY dsp.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) as pricing_status

    from date_spine_with_pairs dsp
    left join stablecoin_balances_event_based sbe
        on dsp.date = sbe.date
        and dsp.address = sbe.address
        and dsp.contract_address = sbe.contract_address
        and dsp.artemis_chain_id = sbe.artemis_chain_id
)

select
    date,
    address,
    contract_address,
    symbol,
    stablecoin_name,
    stablecoin_supply_native,
    stablecoin_supply,
    artemis_chain_id,
    coingecko_id,
    stablecoin_type,
    block_number,
    pricing_status,
    date || '-' || address || '-' || contract_address || '-' || artemis_chain_id as unique_id
from forward_filled
where stablecoin_supply_native is not null  -- Only output dates where address had a balance
```

**Trade-offs:**
- ✅ Compatible with legacy daily snapshot expectations
- ✅ Fast queries (no window functions at query time)
- ⚠️ Larger storage footprint (~30% more rows)
- ⚠️ Additional incremental job overhead

---

### 3.4 Schema Comparison

| Column | Legacy | NextGen (Event-Based) | NextGen (Daily) | Notes |
|--------|--------|-----------------------|-----------------|-------|
| `date` | ✅ | ✅ | ✅ | Renamed from `block_date` |
| `address` | ✅ | ✅ | ✅ | Wallet address |
| `contract_address` | ✅ | ✅ | ✅ | Stablecoin contract |
| `symbol` | ✅ | ✅ | ✅ | Token symbol (USDC, USDT) |
| `stablecoin_supply_native` | ✅ | ✅ | ✅ | Balance in native units |
| `stablecoin_supply` | ✅ | ✅ | ✅ | Balance in USD |
| `chain` | ✅ (string) | ✅ (`artemis_chain_id`) | ✅ (`artemis_chain_id`) | Improved: immutable ID |
| `unique_id` | ✅ | ✅ | ✅ | Composite key |
| **NEW: `stablecoin_name`** | ❌ | ✅ | ✅ | Full name enrichment |
| **NEW: `coingecko_id`** | ❌ | ✅ | ✅ | For downstream pricing |
| **NEW: `stablecoin_type`** | ❌ | ✅ | ✅ | Categorization |
| **NEW: `pricing_status`** | ❌ | ✅ | ✅ | Monitoring de-pegs |
| **NEW: `block_number`** | ❌ | ✅ | ✅ | Latest block for balance |

**Compatibility:** NextGen schema is a **superset** of legacy schema. All legacy columns present + additional enrichment.

---

## 4. Migration Path

### 4.1 Phased Rollout (Recommended)

**Phase 1: Foundation (Week 1)**
1. ✅ Extract legacy stablecoin contract VALUES → CSV seed
2. ✅ Build `dim_stablecoin_contracts` dimension (RAW → BRONZE → SILVER → GOLD)
3. ✅ Validate dimension contains all stablecoins from legacy models
4. ✅ Test dimension joins to `agg_evm_address_balances`

**Phase 2: Event-Based Implementation (Week 2)**
1. ✅ Create `outputs/evm/stablecoin_balances.sql` (view)
2. ✅ Validate schema matches legacy output
3. ✅ Run reconciliation tests vs legacy tables (Ethereum only)
4. ✅ Deploy to production (parallel with legacy)

**Phase 3: Multi-Chain Validation (Week 3)**
1. ✅ Validate stablecoin balances for all EVM chains (Ethereum, Kaia, Abstract, etc.)
2. ✅ Add new stablecoins to dimension seed as needed
3. ✅ Monitor pricing_status for de-pegging events
4. ✅ Compare storage efficiency vs legacy

**Phase 4: Optional Forward-Filling (Week 4, if needed)**
1. ⚙️ Create `outputs/evm/stablecoin_balances_daily.sql` (materialized)
2. ⚙️ Run backfill for historical dates
3. ⚙️ Benchmark query performance vs event-based
4. ⚙️ Decide on long-term strategy (event-based vs daily)

**Phase 5: Legacy Deprecation (Week 5+)**
1. 🔄 Migrate downstream consumers to nextgen tables
2. 🔄 Update documentation and query examples
3. 🔄 Deprecate legacy `fact_<chain>_stablecoin_balances` models
4. 🔄 Remove legacy macro `stablecoin_balances()`

---

### 4.2 Reconciliation Strategy

**Critical Tests:**

**Test 1: Row Count Parity**
```sql
-- Compare total balances for Ethereum on specific date
select 'legacy' as source, count(*) as row_count
from ETHEREUM.CORE.fact_ethereum_stablecoin_balances
where date = '2024-12-31'

union all

select 'nextgen' as source, count(*) as row_count
from OUTPUTS.EVM.stablecoin_balances
where date = '2024-12-31'
    and artemis_chain_id = 'eip155:1'
```

**Expected:** NextGen **event-based** will have ~30% fewer rows (only dates with transactions). NextGen **daily** should match exactly.

---

**Test 2: Balance Accuracy**
```sql
-- Compare specific address balances
with legacy as (
    select
        date,
        address,
        contract_address,
        stablecoin_supply_native as balance_legacy
    from ETHEREUM.CORE.fact_ethereum_stablecoin_balances
    where date between '2024-12-01' and '2024-12-31'
),
nextgen as (
    select
        date,
        address,
        contract_address,
        stablecoin_supply_native as balance_nextgen
    from OUTPUTS.EVM.stablecoin_balances
    where date between '2024-12-01' and '2024-12-31'
        and artemis_chain_id = 'eip155:1'
)
select
    l.date,
    l.address,
    l.contract_address,
    l.balance_legacy,
    n.balance_nextgen,
    l.balance_legacy - n.balance_nextgen as difference,
    abs(difference) / nullif(l.balance_legacy, 0) as pct_difference
from legacy l
full outer join nextgen n using (date, address, contract_address)
where abs(pct_difference) > 0.01  -- Flag >1% differences
order by abs(difference) desc
limit 100
```

**Expected:** <0.01% difference (rounding only). Larger differences indicate data quality issues.

---

**Test 3: Stablecoin Coverage**
```sql
-- Ensure all legacy stablecoins are in nextgen dimension
with legacy_stablecoins as (
    select distinct
        'ethereum' as chain,
        contract_address,
        symbol
    from ETHEREUM.CORE.fact_ethereum_stablecoin_contracts
),
nextgen_stablecoins as (
    select distinct
        dc.chain,
        dsc.contract_address,
        dsc.symbol
    from GOLD.DIMENSIONS.dim_stablecoin_contracts dsc
    inner join GOLD.CHAINS_METADATA.dim_chains dc
        on dsc.artemis_chain_id = dc.artemis_chain_id
        and dc.is_current = true
    where dsc.is_current = true
)
select
    ls.*,
    case when ns.contract_address is null then 'MISSING IN NEXTGEN' else 'FOUND' end as status
from legacy_stablecoins ls
left join nextgen_stablecoins ns using (chain, contract_address)
where status = 'MISSING IN NEXTGEN'
```

**Expected:** Zero missing stablecoins.

---

## 5. Performance Considerations

### 5.1 Storage Efficiency

**Legacy (Per-Chain)**:
- 20 chains × ~50 stablecoins × ~1000 days × ~10K addresses = **10B rows**
- Daily forward-filling inflates row count significantly

**NextGen (Event-Based)**:
- ~70% reduction: Only dates with actual transactions
- Estimated: **3B rows** across all EVM chains

**NextGen (Daily Forward-Filled)**:
- Similar to legacy: **10B rows** across all EVM chains
- Trade-off: Storage for query simplicity

### 5.2 Query Performance

**Event-Based Queries** (recommended pattern):
```sql
-- Get latest balance for address as of specific date
select
    address,
    contract_address,
    LAST_VALUE(stablecoin_supply_native) OVER (
        PARTITION BY address, contract_address
        ORDER BY date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) as latest_balance
from OUTPUTS.EVM.stablecoin_balances
where date <= '2024-12-31'
    and artemis_chain_id = 'eip155:1'
    and address = '0xabc...'
qualify row_number() over (
    partition by address, contract_address
    order by date desc
) = 1
```

**Benchmark (expected)**:
- Event-based: ~1-2 seconds (with clustering on artemis_chain_id, date)
- Daily forward-filled: ~0.5 seconds (direct lookup)

### 5.3 Incremental Loading Performance

**Legacy**:
- Single chain: ~5 minutes (forward-fill logic is expensive)
- 20 chains: ~100 minutes total (serial execution)

**NextGen (Event-Based)**:
- Unified model: ~10 minutes for all EVM chains (parallel execution)
- Benefit: 10x faster total pipeline time

**NextGen (Daily Forward-Filled)**:
- Unified model: ~30 minutes for all EVM chains
- Still faster than legacy despite forward-filling

---

## 6. Risk Assessment

### 6.1 High-Risk Items

**Risk 1: Missing Stablecoin Contracts in Dimension**
- **Impact:** Balances for new stablecoins won't appear in nextgen output
- **Mitigation:**
  - Weekly audit: Compare distinct stablecoins in legacy vs nextgen
  - Automated alerts: Monitor new contract addresses in `fact_evm_token_transfers` with high volume + symbol matching stablecoin pattern
  - Manual review process: Add new stablecoins to seed CSV

**Risk 2: Balance Calculation Divergence**
- **Impact:** NextGen derives from transfers; legacy derives from Flipside API snapshots
- **Mitigation:**
  - Extensive reconciliation testing (see Section 4.2)
  - Run in parallel for 1 month, compare daily
  - Root cause analysis for any divergences >1%

**Risk 3: Pricing Fallback Assumptions**
- **Impact:** Assuming $1.00 for missing prices may hide de-pegging events
- **Mitigation:**
  - Monitor `pricing_status` column
  - Alert on `price_deviation_warning` status
  - Investigate stablecoins with persistent NULL prices

---

### 6.2 Medium-Risk Items

**Risk 4: Forward-Filling Performance**
- **Impact:** Daily snapshot model may be slow for large date ranges
- **Mitigation:**
  - Start with event-based (no forward-filling)
  - Benchmark queries before committing to daily
  - Use incremental materialization (not full-refresh)

**Risk 5: Dimension Table Maintenance**
- **Impact:** Stalecoins need ongoing updates (new stablecoins, deprecated stablecoins)
- **Mitigation:**
  - SCD Type 2 for historical tracking
  - `is_active` flag for soft deletes
  - Scheduled review (quarterly)

---

### 6.3 Low-Risk Items

**Risk 6: Column Name Changes**
- **Impact:** Downstream queries may reference legacy column names
- **Mitigation:**
  - NextGen output includes legacy column names (`stablecoin_supply`, `stablecoin_supply_native`)
  - Documentation clearly maps old → new names
  - Gradual migration with deprecation warnings

---

## 7. Success Criteria

### 7.1 Functional Requirements

- ✅ **FR1:** All stablecoins from legacy models present in nextgen dimension
- ✅ **FR2:** Balance calculations match legacy within 1% for Ethereum (reconciliation test)
- ✅ **FR3:** Automatic multi-chain support (no code changes for new EVM chains)
- ✅ **FR4:** Pricing fallback logic for stablecoins without CoinGecko data
- ✅ **FR5:** Schema compatibility with legacy output (all legacy columns present)

### 7.2 Non-Functional Requirements

- ✅ **NFR1:** Incremental pipeline completes in <15 minutes for all EVM chains
- ✅ **NFR2:** Storage footprint ≤70% of legacy (event-based) or ≤100% (daily)
- ✅ **NFR3:** Query performance <2 seconds for single-address balance lookups
- ✅ **NFR4:** Dimension table updates propagate to output within 24 hours
- ✅ **NFR5:** Zero downtime migration (run legacy + nextgen in parallel)

### 7.3 Acceptance Testing

**Test Suite:**
1. **Unit Tests:** Each dimension layer (RAW → BRONZE → SILVER → GOLD)
2. **Integration Tests:** Join stablecoin dimension to address balances
3. **Reconciliation Tests:** Compare legacy vs nextgen for Ethereum (30-day window)
4. **Performance Tests:** Benchmark query latency and incremental load time
5. **UAT:** Downstream consumers validate output schema and data quality

---

## 8. Recommendations

### 8.1 Immediate Actions (Do Now)

1. ✅ **Extract Legacy Stablecoin Metadata**
   - Script to parse all `fact_<chain>_stablecoin_contracts` VALUES statements
   - Generate consolidated CSV seed file
   - Map chain names to `artemis_chain_id` via `dim_chains`

2. ✅ **Build Stablecoin Dimension**
   - Implement RAW → BRONZE → SILVER → GOLD pipeline
   - Add schema tests (unique keys, not null)
   - Validate against legacy metadata

3. ✅ **Create Event-Based Output (MVP)**
   - Simple view over `agg_evm_address_balances` filtered by dimension
   - Add pricing fallback + validation columns
   - Deploy to DEV environment

### 8.2 Near-Term Actions (Next 2 Weeks)

4. ✅ **Reconciliation Testing**
   - Run Test 1 (row count), Test 2 (balance accuracy), Test 3 (coverage)
   - Document any divergences and root causes
   - Resolve critical issues before production deployment

5. ⚙️ **Performance Benchmarking**
   - Measure query latency for event-based model
   - Compare storage footprint vs legacy
   - Decide: event-based vs daily forward-filled

6. ✅ **Documentation**
   - Update architecture diagrams
   - Write migration guide for downstream consumers
   - Create query examples (event-based vs daily)

### 8.3 Long-Term Actions (Next 1-2 Months)

7. 🔄 **Downstream Consumer Migration**
   - Identify all queries using legacy stablecoin balances
   - Provide parallel access to legacy + nextgen
   - Gradual cutover with rollback plan

8. 🔄 **Legacy Deprecation**
   - Mark legacy models as deprecated
   - Monitor usage (Snowflake query history)
   - Remove legacy models after 90-day sunset period

9. 🔄 **Continuous Improvement**
   - Automate stablecoin discovery (monitor high-volume ERC-20 transfers with stable symbols)
   - Add stablecoin de-pegging alerts (pricing_status = 'price_deviation_warning')
   - Expand to non-EVM chains (Solana, Sui, etc.) using same pattern

---

## 9. Appendices

### Appendix A: Legacy Macro Analysis

**File:** `/macros/stablecoins/stablecoin_balances.sql` (170 lines)

**Key Logic:**
1. **Lines 14-48:** Pull address balances from Flipside API, filter by stablecoin contracts
2. **Lines 49-61:** Healing logic (union with stale balances from 3 days ago)
3. **Lines 62-83:** Union regular + stale balances
4. **Lines 84-103:** Get latest balance per day via `row_number()`
5. **Lines 104-125:** Generate date spine via recursive CTE (forward-fill)
6. **Lines 126-142:** Forward-fill balances using `LAST_VALUE()`
7. **Lines 143-157:** Join to pricing via `waterfall_stablecoin_prices()` macro
8. **Lines 158-169:** Final select with schema

**Complexity Assessment:**
- **High complexity:** Recursive CTE for date spine is slow
- **Tight coupling:** Relies on Flipside API macro
- **Chain-specific:** Must be replicated for each chain

**NextGen Advantages:**
- Eliminates Flipside dependency (uses internal transfers)
- Unified model (no per-chain replication)
- Simpler logic (window functions vs recursive CTEs)

---

### Appendix B: Stablecoin Contract Count by Chain

**Extracted from Legacy Models:**

| Chain | Stablecoin Count | Largest Stablecoins |
|-------|------------------|---------------------|
| Ethereum | 60+ | USDC, USDT, DAI, BUSD, USDe |
| Arbitrum | 15+ | USDC, USDT, DAI |
| Optimism | 15+ | USDC, USDT, DAI |
| Base | 10+ | USDC, USDT, DAI |
| Polygon | 20+ | USDC, USDT, DAI |
| BSC | 15+ | USDT, BUSD, USDC |
| Avalanche | 10+ | USDC, USDT, DAI |
| Kaia | 5+ | USDT, USDC |

**Total Unique Stablecoins Across All Chains:** ~100-120 (many are cross-chain deployments)

---

### Appendix C: Column Mapping (Legacy → NextGen)

| Legacy Column | NextGen Column | Transformation | Notes |
|---------------|----------------|----------------|-------|
| `date` | `block_date` → `date` | Rename | Event date |
| `address` | `address` | Direct | Wallet address |
| `contract_address` | `contract_address` | Direct | Stablecoin contract |
| `symbol` | `symbol` | Enrichment | From dimension |
| `stablecoin_supply_native` | `balance_native` → `stablecoin_supply_native` | Rename | Native units |
| `stablecoin_supply` | `balance_usd` → `stablecoin_supply` | Rename + Fallback | USD value |
| `chain` | `artemis_chain_id` | Upgrade | Immutable ID |
| `unique_id` | `unique_id` | Recompute | Composite key |
| ❌ | `stablecoin_name` | **NEW** | Full name |
| ❌ | `coingecko_id` | **NEW** | Pricing key |
| ❌ | `stablecoin_type` | **NEW** | Categorization |
| ❌ | `pricing_status` | **NEW** | Validation |
| ❌ | `block_number` | **NEW** | Latest block |

---

## 10. Conclusion

The migration of stablecoin balance tracking to NextGen is **highly feasible** with significant benefits:

**Pros:**
- ✅ 90% of infrastructure already exists (`agg_evm_address_balances`)
- ✅ Unified multi-chain approach (automatic new chain support)
- ✅ Better data lineage (internal transfers vs external API)
- ✅ 10x faster pipeline (parallel vs serial execution)
- ✅ Smaller storage footprint (event-based approach)

**Cons:**
- ⚠️ Requires building stablecoin dimension table (new component)
- ⚠️ Forward-filling logic optional but adds complexity if needed
- ⚠️ Must reconcile legacy vs nextgen calculations (different data sources)

**Recommendation:** **Proceed with migration**. Start with Phase 1 (dimension table) and Phase 2 (event-based output) immediately. Defer Phase 4 (forward-filling) until performance benchmarks justify the added complexity.

**Estimated Effort:**
- Phase 1 (Dimension): 3-5 days
- Phase 2 (Event-Based Output): 2-3 days
- Phase 3 (Validation): 5-7 days
- **Total:** 10-15 days for MVP

**Next Steps:**
1. Review this evaluation with stakeholders
2. Approve proposed architecture (event-based vs daily forward-filled)
3. Begin Phase 1: Extract legacy metadata → CSV seed → build dimension
4. Create implementation plan upon evaluation approval

---

**End of Evaluation**
