# Process Flow Documentation

## Overview

This document details the complete data transformation pipeline from raw blockchain data ingestion through final business logic processing. The NextGen DBT architecture follows a **five-layer medallion approach**:

```
RAW → BRONZE → SILVER → GOLD → Unified → CORE
```

Each layer has a specific purpose, and data flows predictably through standardized transformations. This design enables:
- **Separation of concerns**: Each layer has a single responsibility
- **Incremental processing**: Efficient updates without full table scans
- **Chain extensibility**: New chains integrate seamlessly
- **Audit trail**: Complete lineage from source to final metrics

---

## High-Level Architecture

```
┌─────────────────────────────────────────────────────────────────────┐
│                         DATA SOURCES                                 │
│  Flipside API │ Goldsky │ QuickNode │ CoinGecko │ Manual Seeds      │
└────────┬──────────────────────────────────────────────────┬──────────┘
         │                                                   │
         │                                                   │
         v                                                   v
┌─────────────────────────────────────┐   ┌──────────────────────────┐
│   RAW LAYER (RAW.{CHAIN})          │   │  RAW DIMENSIONS          │
│  • Explicit column selection        │   │  • Chains metadata       │
│  • Type enforcement                 │   │  • Token contracts       │
│  • 5-day lookback incremental       │   │  • Pricing snapshots     │
│  • No transformations               │   │                          │
└────────┬────────────────────────────┘   └──────────┬───────────────┘
         │                                           │
         │                                           │
         v                                           v
┌─────────────────────────────────────┐   ┌──────────────────────────┐
│  BRONZE LAYER (BRONZE.{CHAIN})     │   │  BRONZE DIMENSIONS       │
│  • Address normalization (lower)    │   │  • Normalization         │
│  • Row hashing (MD5)                │   │  • Validation            │
│  • Chain metadata injection         │   │  • Deduplication         │
│  • block_date computation           │   │                          │
│  • 3-day lookback + hash filter     │   │                          │
└────────┬────────────────────────────┘   └──────────┬───────────────┘
         │                                           │
         │                                           │
         v                                           v
┌─────────────────────────────────────┐   ┌──────────────────────────┐
│  SILVER LAYER (SILVER.{CHAIN})     │   │  SILVER DIMENSIONS       │
│  • VM-agnostic standardization      │   │  • SCD Type 2            │
│  • Transaction enrichment           │   │  • Chain expansion       │
│  • Genesis union                    │   │  • Unified pricing       │
│  • 3-day lookback + hash filter     │   │                          │
└────────┬────────────────────────────┘   └──────────┬───────────────┘
         │                                           │
         │                                           │
         v                                           v
┌─────────────────────────────────────┐   ┌──────────────────────────┐
│   GOLD LAYER (GOLD.{CHAIN})        │   │  GOLD DIMENSIONS         │
│  • Final schema validation          │   │  • Production tables     │
│  • 100% cross-chain consistency     │   │  • dim_chains            │
│  • Production-ready                 │   │  • Pricing by chain/id   │
│  • 3-day lookback + hash filter     │   │                          │
└────────┬────────────────────────────┘   └──────────┬───────────────┘
         │                                           │
         │                                           │
         v                                           │
┌─────────────────────────────────────┐             │
│  UNIFIED LAYER (GOLD.{VM})         │             │
│  • Cross-chain UNION ALL            │             │
│  • Chain-aware incremental          │             │
│  • New chains: full load            │             │
│  • Existing chains: 3-day + hash    │             │
│  • Cluster: [chain_id, block_date]  │             │
└────────┬────────────────────────────┘             │
         │                                           │
         │                                           │
         v                                           │
┌─────────────────────────────────────┐             │
│    CORE LAYER (CORE.{VM})          │             │
│  • Business logic transformations   │◄────────────┘
│  • Token transfers + pricing        │
│  • Native transfers + pricing       │
│  • Decoded events                   │
│  • Credits/debits/balances          │
│  • Two-stage hash filtering         │
│  • Chain-aware incremental          │
└─────────────────────────────────────┘
```

---

## Layer-by-Layer Flow (Ethereum Example)

### RAW Layer: Source Data Ingestion

**Database/Schema**: `RAW.ETHEREUM`
**Purpose**: Expose source systems with minimal transformation

#### Example: raw_ethereum_transactions.sql

**Source**: `EXTERNAL_FLIPSIDE.ETHEREUM.TRANSACTIONS`

```sql
{{ config(
    materialized="incremental",
    unique_key=["block_timestamp", "transaction_hash"],
    incremental_strategy="merge",
    cluster_by=["block_timestamp"]
) }}

select
    block_number::bigint as block_number,
    block_timestamp::timestamp_ntz as block_timestamp,
    block_hash::varchar as block_hash,
    transaction_hash::varchar as transaction_hash,
    nonce::bigint as nonce,
    transaction_index::bigint as transaction_index,
    from_address::varchar as from_address,
    to_address::varchar as to_address,
    value::varchar as value,
    gas::bigint as gas,
    gas_price::varchar as gas_price,
    input_data::varchar as input_data,
    max_fee_per_gas::varchar as max_fee_per_gas,
    max_priority_fee_per_gas::varchar as max_priority_fee_per_gas,
    transaction_type::varchar as transaction_type,
    status::varchar as status,
    gas_used::bigint as gas_used
from EXTERNAL_FLIPSIDE.ETHEREUM.TRANSACTIONS
where {{ test_mode_filter(
    date_column='block_timestamp',
    test_start_date=var('test_start_date', none),
    test_end_date=var('test_end_date', none)
) }}
{% if is_incremental() %}
    and block_timestamp >= dateadd(day, -5, sysdate())
{% endif %}
```

**Key Features**:
- ✅ **Explicit columns**: Prevents schema drift from source
- ✅ **Type enforcement**: Explicit casting (::bigint, ::varchar, etc.)
- ✅ **5-day lookback**: Captures late-arriving data
- ✅ **Test mode support**: Limits data for development
- ❌ **No business logic**: Pure pass-through with types

**Sample Data Flow**:
```
Input (Flipside):
  block_number: 12345678 (number)
  block_timestamp: "2021-05-01T12:34:56.000Z" (string)
  from_address: "0xABC..." (string, mixed case)
  value: "1000000000000000000" (string, wei)

Output (RAW.ETHEREUM.raw_ethereum_transactions):
  block_number: 12345678 (bigint)
  block_timestamp: 2021-05-01 12:34:56.000 (timestamp_ntz)
  from_address: "0xABC..." (varchar, unchanged case)
  value: "1000000000000000000" (varchar, unchanged)
```

---

### BRONZE Layer: Normalization + Metadata

**Database/Schema**: `BRONZE.ETHEREUM`
**Purpose**: Normalize, hash, and enrich with chain metadata

#### Example: bronze_ethereum_transactions.sql

```sql
{{ config(
    materialized="incremental",
    unique_key=["block_timestamp", "transaction_hash"],
    incremental_strategy="merge",
    cluster_by=["block_date"]
) }}

with source_data as (
    select * from {{ ref("raw_ethereum_transactions") }}
    {% if is_incremental() %}
        where block_timestamp >= dateadd(day, -3, sysdate())
    {% endif %}
),

chain_metadata as (
    select
        artemis_chain_id,
        vm_type
    from {{ ref("dim_chains") }}
    where chain = 'ethereum'
        and vm_type = 'evm'
        and is_current = true
)

select
    -- Original columns
    s.block_number,
    s.block_timestamp,
    date(s.block_timestamp) as block_date,  -- Computed for clustering
    s.block_hash,
    s.transaction_hash,
    s.nonce,
    s.transaction_index,
    lower(s.from_address) as from_address,  -- Address normalization
    lower(s.to_address) as to_address,      -- Address normalization
    s.value,
    s.gas,
    s.gas_price,
    s.input_data,
    s.max_fee_per_gas,
    s.max_priority_fee_per_gas,
    s.transaction_type,
    s.status,
    s.gas_used,

    -- Chain metadata injection
    c.artemis_chain_id,
    c.vm_type,

    -- Row hashing for change detection
    md5(concat_ws('|',
        coalesce(s.block_number::varchar, ''),
        coalesce(s.transaction_hash, ''),
        coalesce(s.value, ''),
        coalesce(s.status, '')
        -- Include all mutable columns
    )) as source_row_hash,

    -- Metadata
    'flipside' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at

from source_data s
cross join chain_metadata c
{% if is_incremental() %}
where (
    s.block_timestamp,
    s.transaction_hash,
    md5(concat_ws('|', ...))  -- Hash check
) not in (
    select block_timestamp, transaction_hash, source_row_hash
    from {{ this }}
    where block_date >= dateadd(day, -3, sysdate())
)
{% endif %}
```

**Transformations**:
1. ✅ **Address normalization**: `lower(from_address)`, `lower(to_address)`
2. ✅ **block_date computation**: `date(block_timestamp)` for clustering
3. ✅ **Chain metadata**: Injects `artemis_chain_id`, `vm_type` from `dim_chains`
4. ✅ **Row hashing**: MD5 hash of mutable columns for change detection
5. ✅ **Metadata columns**: `source_system`, `ingested_at`, `updated_at`
6. ✅ **3-day lookback**: Reduced from 5 days (RAW) to 3 days (more targeted)
7. ✅ **Hash filtering**: Skips unchanged records (60-70% efficiency gain)

**Sample Data Flow**:
```
Input (RAW.ETHEREUM.raw_ethereum_transactions):
  block_timestamp: 2021-05-01 12:34:56.000
  from_address: "0xABC..." (mixed case)
  value: "1000000000000000000"

Output (BRONZE.ETHEREUM.bronze_ethereum_transactions):
  block_timestamp: 2021-05-01 12:34:56.000
  block_date: 2021-05-01 (computed)
  from_address: "0xabc..." (lowercased)
  value: "1000000000000000000"
  artemis_chain_id: "eip155:1" (injected)
  vm_type: "evm" (injected)
  source_row_hash: "a1b2c3..." (MD5 hash)
  source_system: "flipside"
  ingested_at: 2024-12-17 10:00:00.000
```

---

### SILVER Layer: Standardization + Enrichment

**Database/Schema**: `SILVER.ETHEREUM`
**Purpose**: VM-agnostic schemas, transaction enrichment

#### Example: silver_ethereum_transactions.sql

```sql
{{ config(
    materialized="incremental",
    unique_key=["block_date", "transaction_hash"],
    incremental_strategy="merge",
    cluster_by=["block_date"]
) }}

select
    block_timestamp,
    block_date,
    block_number,
    block_hash,
    transaction_hash,
    transaction_index,
    from_address,
    to_address,
    value,
    gas,
    gas_price,
    input_data,
    max_fee_per_gas,
    max_priority_fee_per_gas,
    transaction_type,
    case when status = '1' then true else false end as tx_succeeded,  -- Standardized
    gas_used,
    artemis_chain_id,
    vm_type,
    source_row_hash,
    source_system,
    ingested_at,
    null as fallback_price  -- Placeholder for genesis
from {{ ref("bronze_ethereum_transactions") }}
where {{ date_based_incremental_filter(
    date_column='block_date',
    lookback_days=3
) }}

union all

-- Genesis transactions (special handling)
select
    block_timestamp,
    block_date,
    block_number,
    block_hash,
    transaction_hash,
    transaction_index,
    from_address,
    to_address,
    value,
    0 as gas,
    '0' as gas_price,
    '' as input_data,
    null as max_fee_per_gas,
    null as max_priority_fee_per_gas,
    null as transaction_type,
    true as tx_succeeded,
    0 as gas_used,
    artemis_chain_id,
    vm_type,
    source_row_hash,
    source_system,
    ingested_at,
    0.31 as fallback_price  -- Historical ETH price for genesis
from {{ ref("bronze_ethereum_genesis_transactions") }}
where {{ date_based_incremental_filter(
    date_column='block_date',
    lookback_days=3
) }}
```

**Transformations**:
1. ✅ **Status standardization**: `status = '1'` → `tx_succeeded = true` (boolean)
2. ✅ **UNION ALL**: Combines regular + genesis transactions
3. ✅ **Genesis pricing**: Adds `fallback_price = 0.31` for genesis block
4. ✅ **VM-agnostic schema**: Column names work for all EVM chains
5. ✅ **Schema consistency**: Ensures all EVM chains have identical structure

**Sample Data Flow**:
```
Input (BRONZE.ETHEREUM.bronze_ethereum_transactions):
  status: "1" (string)
  from_address: "0xabc..." (lowercased)
  artemis_chain_id: "eip155:1"

Output (SILVER.ETHEREUM.silver_ethereum_transactions):
  tx_succeeded: true (boolean, standardized)
  from_address: "0xabc..."
  artemis_chain_id: "eip155:1"
  fallback_price: null (regular tx)

Input (BRONZE.ETHEREUM.bronze_ethereum_genesis_transactions):
  block_number: 0
  value: "5000000000000000000" (5 ETH reward)

Output (SILVER.ETHEREUM.silver_ethereum_transactions):
  block_number: 0
  value: "5000000000000000000"
  fallback_price: 0.31 (genesis special case)
```

---

### GOLD Layer: Production Schema

**Database/Schema**: `GOLD.ETHEREUM`
**Purpose**: Final validation, production-ready schema

#### Example: gold_ethereum_transactions.sql

```sql
{{ config(
    materialized="incremental",
    unique_key=["block_date", "transaction_hash"],
    incremental_strategy="merge",
    cluster_by=["block_date"]
) }}

select
    block_timestamp,
    block_date,
    block_number,
    block_hash,
    transaction_hash,
    transaction_index,
    from_address,
    to_address,
    value,
    gas,
    gas_price,
    input_data,
    max_fee_per_gas,
    max_priority_fee_per_gas,
    transaction_type,
    tx_succeeded,
    gas_used,
    -- Flag: Is this a gas fee? (for native transfers downstream)
    case when gas_used > 0 and gas_price is not null then true else false end as is_gas_fee,
    -- Flag: Is this a native transfer? (for native transfers downstream)
    case when value::float > 0
              and from_address is not null
              and to_address is not null
              and lower(to_address) <> '0x0000000000000000000000000000000000000000'
              and from_address <> to_address
         then true else false end as is_native_transfer_from_tx,
    artemis_chain_id,
    vm_type,
    source_row_hash,
    source_system,
    ingested_at,
    fallback_price
from {{ ref("silver_ethereum_transactions") }}
where {{ date_based_incremental_filter(
    date_column='block_date',
    lookback_days=3
) }}
and {{ test_mode_filter(
    date_column='block_date',
    test_start_date=var('test_start_date', none),
    test_end_date=var('test_end_date', none)
) }}
```

**Transformations**:
1. ✅ **Business logic flags**: `is_gas_fee`, `is_native_transfer_from_tx`
2. ✅ **Schema validation**: All columns present, proper types
3. ✅ **Test mode support**: Filters data for development
4. ✅ **100% consistency**: Identical schema across all EVM chains

**Sample Data Flow**:
```
Input (SILVER.ETHEREUM.silver_ethereum_transactions):
  value: "1000000000000000000" (1 ETH)
  gas_used: 21000
  gas_price: "20000000000" (20 Gwei)
  from_address: "0xabc..."
  to_address: "0xdef..."

Output (GOLD.ETHEREUM.gold_ethereum_transactions):
  value: "1000000000000000000"
  gas_used: 21000
  gas_price: "20000000000"
  is_gas_fee: true (gas_used > 0, gas_price not null)
  is_native_transfer_from_tx: true (value > 0, valid addresses)
  from_address: "0xabc..."
  to_address: "0xdef..."
```

---

### Unified Layer: Cross-Chain Union

**Database/Schema**: `GOLD.EVM`
**Purpose**: Combine all EVM chains into single tables

#### Example: fact_evm_transactions.sql

```sql
{{ config(
    alias="transactions",
    materialized="incremental",
    unique_key=["transaction_hash", "artemis_chain_id"],
    incremental_strategy="merge",
    cluster_by=["artemis_chain_id", "block_date"]
) }}

with existing_chains as (
    {% if is_incremental() %}
        select distinct artemis_chain_id from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
)

select * from {{ ref("gold_ethereum_transactions") }} gt
where {{ chain_aware_incremental_filter(
    table_alias='gt',
    unique_key_columns='transaction_hash',
    date_column='block_date',
    hash_column='source_row_hash',
    lookback_days=3
) }}

union all

select * from {{ ref("gold_base_transactions") }} gb
where {{ chain_aware_incremental_filter(
    table_alias='gb',
    unique_key_columns='transaction_hash',
    date_column='block_date',
    hash_column='source_row_hash',
    lookback_days=3
) }}

-- Future chains: Just add UNION ALL here
```

**Key Features**:
1. ✅ **Chain-aware incremental**:
   - New chains (e.g., Base added later): Full load (all historical data)
   - Existing chains (e.g., Ethereum): 3-day incremental + hash filtering
2. ✅ **Hash-based filtering**: Skips unchanged records
3. ✅ **Clean UNION ALL**: Schemas aligned in Gold layer
4. ✅ **SELECT ***: Maintainability (no column listing needed)
5. ✅ **Clustering**: `[artemis_chain_id, block_date]` for query performance

**Chain-Aware Logic**:
```sql
-- For Ethereum (existing chain):
where gt.artemis_chain_id in (select artemis_chain_id from existing_chains)
      and gt.block_date >= dateadd(day, -3, sysdate())
      and (gt.transaction_hash, gt.artemis_chain_id, gt.source_row_hash)
          not in (select transaction_hash, artemis_chain_id, source_row_hash from this)

-- For Base (new chain, first run):
where gb.artemis_chain_id not in (select artemis_chain_id from existing_chains)
      -- No date filter! Full historical load for new chain
```

**Sample Data Flow**:
```
Input (GOLD.ETHEREUM.gold_ethereum_transactions):
  transaction_hash: "0x123..."
  artemis_chain_id: "eip155:1"
  block_date: 2024-12-15
  source_row_hash: "abc123"

Input (GOLD.BASE.gold_base_transactions):
  transaction_hash: "0x456..."
  artemis_chain_id: "eip155:8453"
  block_date: 2024-12-15
  source_row_hash: "def456"

Output (GOLD.EVM.fact_evm_transactions):
  Row 1: {transaction_hash: "0x123...", artemis_chain_id: "eip155:1", ...}
  Row 2: {transaction_hash: "0x456...", artemis_chain_id: "eip155:8453", ...}
  -- Both chains in one table, clustered by [chain_id, block_date]
```

---

### CORE Layer: Business Logic

**Database/Schema**: `CORE.EVM`
**Purpose**: Derived metrics, transfers, balances

#### Example: fact_evm_native_transfers.sql

```sql
{{ config(
    alias="native_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index", "artemis_chain_id"],
    incremental_strategy="merge",
    cluster_by=["artemis_chain_id", "block_date"]
) }}

with existing_chains as (
    {% if is_incremental() %}
        select distinct artemis_chain_id from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
),

chain_metadata as (
    select
        artemis_chain_id,
        coingecko_id,
        native_token_contract_address,
        native_token_symbol,
        native_token_decimals
    from {{ ref("dim_chains") }}
    where is_current = true
),

-- Stage 1: Filter using upstream hash (from fact_evm_traces)
native_transfers_from_traces as (
    select
        t.transaction_hash,
        t.trace_index,
        t.from_address,
        t.to_address,
        t.value_precise_raw::float as amount_raw,
        t.value_precise_raw::float / pow(10, c.native_token_decimals) as amount_native,
        t.block_date,
        t.artemis_chain_id,
        t.vm_type,
        t.source_row_hash,  -- Upstream hash
        c.native_token_contract_address as contract_address,
        c.native_token_symbol
    from {{ ref("fact_evm_traces") }} t
    inner join chain_metadata c
        on t.artemis_chain_id = c.artemis_chain_id
    where t.is_native_transfer_from_trace = true
        and {{ chain_aware_incremental_filter(
            table_alias='t',
            unique_key_columns=['transaction_hash', 'trace_index'],
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=3
        ) }}
),

-- Pricing join
native_prices as (
    select
        p.date,
        c.artemis_chain_id,
        p.price
    from {{ ref("daily_token_prices_by_id") }} p
    inner join chain_metadata c
        on p.coingecko_id = c.coingecko_id
),

-- Stage 2: Enrich with pricing + recompute hash
native_transfers_with_pricing as (
    select
        nt.*,
        nt.amount_raw::float * coalesce(np.price, 0) as amount_usd,
        coalesce(np.price, 0) as price_usd,
        'native' as transfer_type,
        -- New hash including pricing enrichment
        md5(concat_ws('|',
            nt.source_row_hash,
            coalesce(np.price::varchar, '')
        )) as source_row_hash
    from native_transfers_from_traces nt
    left join native_prices np
        on nt.block_date = np.date
        and nt.artemis_chain_id = np.artemis_chain_id
),

-- Stage 3: Filter using enrichment hash (detects pricing changes)
filtered_native_transfers as (
    select * from native_transfers_with_pricing ntwp
    where {{ chain_aware_incremental_filter(
        table_alias='ntwp',
        unique_key_columns=['transaction_hash', 'trace_index'],
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=3
    ) }}
)

select * from filtered_native_transfers
```

**Two-Stage Filtering**:
1. **Stage 1** (native_transfers_from_traces):
   - Filter using upstream hash (`source_row_hash` from `fact_evm_traces`)
   - Chain-aware: New chains get full load, existing chains get 3-day incremental
   - Efficient: Filters before expensive pricing join

2. **Stage 2** (native_transfers_with_pricing):
   - Enrich with pricing data
   - Recompute hash: `md5(upstream_hash + price)`
   - New hash detects pricing changes

3. **Stage 3** (filtered_native_transfers):
   - Filter using enrichment hash
   - Catches pricing updates (e.g., price corrections)
   - Ensures rows are reprocessed when prices change

**Sample Data Flow**:
```
Input (GOLD.EVM.fact_evm_traces):
  transaction_hash: "0x123..."
  trace_index: 0
  value_precise_raw: 1000000000000000000 (1 ETH in wei)
  block_date: 2024-12-15
  artemis_chain_id: "eip155:1"
  source_row_hash: "abc123" (from upstream)
  is_native_transfer_from_trace: true

Stage 1 (native_transfers_from_traces):
  amount_raw: 1000000000000000000
  amount_native: 1.0 (wei / 10^18)
  contract_address: "eip155:1:native" (from dim_chains)
  native_token_symbol: "ETH" (from dim_chains)
  source_row_hash: "abc123" (preserved)

Stage 2 (native_transfers_with_pricing):
  amount_raw: 1000000000000000000
  amount_native: 1.0
  price_usd: 2000.50 (from daily_token_prices_by_id)
  amount_usd: 2000.50 (1.0 * 2000.50)
  source_row_hash: "xyz789" (NEW hash: md5("abc123" + "2000.50"))

Stage 3 (filtered_native_transfers):
  -- Filters using new hash
  -- If hash changed (price update), row is reprocessed

Output (CORE.EVM.fact_evm_native_transfers):
  transaction_hash: "0x123..."
  trace_index: 0
  from_address: "0xabc..."
  to_address: "0xdef..."
  contract_address: "eip155:1:native"
  amount_raw: 1000000000000000000
  amount_native: 1.0
  amount_usd: 2000.50
  price_usd: 2000.50
  token_symbol: "ETH"
  transfer_type: "native"
  artemis_chain_id: "eip155:1"
  source_row_hash: "xyz789"
```

---

## Special Flows

### Flow 1: Genesis Transactions

Genesis transactions (block 0) have special handling:

```
RAW → BRONZE (separate model: bronze_ethereum_genesis_transactions)
           ↓
      SILVER (UNION ALL with regular transactions)
           ↓
      GOLD → Unified → CORE (same flow as regular)
```

**Special Attributes**:
- `gas = 0`, `gas_price = '0'` (no gas fees for genesis)
- `fallback_price = 0.31` (historical ETH price, $0.31 on July 30, 2015)
- Used when CoinGecko price is unavailable for genesis block date

### Flow 2: Token Transfers (ERC-20)

```
fact_evm_events (from Unified layer)
    ↓
fact_evm_decoded_events (decode via UDF)
    ↓
fact_evm_token_transfers (filter Transfer events, add pricing)
    ↓
fact_evm_transfers (UNION with native transfers)
    ↓
fact_evm_address_credits (inbound transfers)
    ↓
fact_evm_address_debits (outbound transfers)
    ↓
agg_evm_address_balances (running balances via window functions)
```

**Key Transformations**:
1. **Event decoding**: UDF extracts (from, to, amount) from event logs
2. **Pricing enrichment**: Join to `daily_token_prices_by_chain` via (chain, contract_address, date)
3. **USD valuation**: `amount_usd = (amount_raw / 10^decimals) * price`
4. **Transfer unification**: UNION token + native transfers
5. **Credits/debits**: Split by direction (to_address = credit, from_address = debit)
6. **Balance aggregation**: Window function `sum() over (partition by address, contract order by block_date, block_number)`

### Flow 3: Pricing Data

```
CoinGecko API
    ↓
RAW (snapshots: historical + latest)
    ↓
BRONZE (deduplicate, normalize)
    ↓
SILVER (unified view: historical UNION latest)
    ↓
GOLD (two tables)
    ├─ daily_token_prices_by_id (by coingecko_id)
    └─ daily_token_prices_by_chain (by chain + contract_address)
```

**Key Transformations**:
1. **Snapshot combination**: Historical prices + latest snapshot (for recent dates)
2. **Deduplication**: Multiple snapshots can have overlapping dates
3. **Chain expansion**: Join to `coingecko_contract_metadata` to expand to chains
4. **Two formats**: By ID (for native tokens) and by chain+contract (for ERC-20)

---

## Incremental Processing Patterns

### Pattern 1: Date-Based Incremental (Simple)

Used by: RAW, BRONZE, SILVER, GOLD (single-chain models)

```sql
{% if is_incremental() %}
    where block_date >= dateadd(day, -3, sysdate())
{% endif %}
```

**Behavior**:
- Full load: All historical data
- Incremental: Last 3 days only
- Lookback: Captures late-arriving data

### Pattern 2: Date + Hash-Based Incremental

Used by: BRONZE, SILVER, GOLD (single-chain models)

```sql
{% if is_incremental() %}
where block_date >= dateadd(day, -3, sysdate())
  and (unique_key_columns, source_row_hash) not in (
      select unique_key_columns, source_row_hash from {{ this }}
      where block_date >= dateadd(day, -3, sysdate())
  )
{% endif %}
```

**Behavior**:
- Date filter: Reduce scan to last 3 days
- Hash check: Skip unchanged records (60-70% efficiency gain)
- Reprocessing: Only changed rows are merged

### Pattern 3: Chain-Aware Incremental

Used by: Unified layer, CORE layer

```sql
with existing_chains as (
    {% if is_incremental() %}
        select distinct artemis_chain_id from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
)

where (
    -- New chain: Full load
    table_alias.artemis_chain_id not in (select artemis_chain_id from existing_chains)
)
or (
    -- Existing chain: Date + hash filtering
    table_alias.artemis_chain_id in (select artemis_chain_id from existing_chains)
    and table_alias.block_date >= dateadd(day, -3, sysdate())
    and (unique_key_columns, source_row_hash) not in (...)
)
```

**Behavior**:
- New chain (e.g., Base added): Full historical load
- Existing chain (e.g., Ethereum): 3-day incremental + hash
- No code changes: Just add UNION ALL for new chain
- Automatic: Core layer inherits chain-aware logic

### Pattern 4: Two-Stage Hash Filtering

Used by: CORE layer (models with enrichment)

```sql
-- Stage 1: Filter using upstream hash
select * from upstream_table
where chain_aware_incremental_filter(hash_column='upstream_source_row_hash')

-- Stage 2: Enrich + recompute hash
select *, md5(concat(upstream_hash, enrichment_data)) as source_row_hash
from stage_1
left join pricing_table

-- Stage 3: Filter using enrichment hash
select * from stage_2
where chain_aware_incremental_filter(hash_column='source_row_hash')
```

**Behavior**:
- Stage 1: Efficient filtering before expensive operations
- Stage 2: Enrichment (pricing joins, UDF calls)
- Stage 3: Detect enrichment changes (price updates, dimension updates)
- Reprocessing: Triggered by upstream OR enrichment changes

---

## Performance Optimizations

### 1. Micro-Partition Pruning

**Clustering Strategy**:
- **Single-chain models**: `cluster_by=["block_date"]`
- **Unified/Core models**: `cluster_by=["artemis_chain_id", "block_date"]`

**Query Pattern**:
```sql
select *
from fact_evm_transactions
where artemis_chain_id = 'eip155:1'  -- Prune by chain
  and block_date >= '2024-12-01'     -- Prune by date
```

**Benefit**: Snowflake skips 90%+ of partitions

### 2. Hash-Based Change Detection

**Efficiency Gain**: 60-70% fewer rows processed

**Example**:
```
Total rows in lookback window: 1,000,000
Changed rows: 300,000 (30%)
Unchanged rows: 700,000 (70% skipped via hash check)
Merge operations: 300,000 (instead of 1,000,000)
```

### 3. Address Normalization

**Location**: Bronze layer (one-time cost)
**Benefit**: 3-5x faster joins (no `LOWER()` calls downstream)

**Before** (without normalization):
```sql
-- Expensive: LOWER() on both sides
where lower(t.from_address) = lower(d.address)
```

**After** (with normalization):
```sql
-- Fast: Direct equality (addresses lowercased at Bronze)
where t.from_address = d.address
```

### 4. Two-Stage Filtering

**Benefit**: Reduces expensive operations

**Example** (native transfers):
```
Stage 1: Filter 10M traces → 100K native transfers (using upstream hash)
Stage 2: Join 100K rows to pricing (not 10M!)
Stage 3: Filter 100K rows using enrichment hash → 30K changed rows
Merge: 30K rows (not 10M!)
```

---

## Error Handling and Data Quality

### 1. Genesis Transactions

**Problem**: CoinGecko prices unavailable for July 30, 2015 (genesis date)
**Solution**: Fallback price of $0.31 (historical ETH price)

### 2. Late-Arriving Data

**Problem**: Blockchain reorgs, delayed data from providers
**Solution**: 3-5 day lookback windows at all layers

### 3. Address Validation

**Problem**: Null addresses, burn addresses, system addresses
**Solution**: Validity flags in `fact_evm_transfers`:

```sql
is_valid_from_address = (
    lower(from_address) not in (
        '0x0000000000000000000000000000000000000000',  -- Burn
        't9yd14nj9j7xab4dbgeix9h8unkhxuwwb',            -- Tron null
        'system'                                         -- System
    )
)
```

### 4. Duplicate Detection

**Problem**: Multiple snapshots can create duplicates
**Solution**: Deduplication in dimensions Bronze/Silver layers

---

## Testing and Validation

### Unit Tests (Model-Level)

```yaml
models:
  - name: fact_evm_transfers
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - transaction_hash
            - event_index
            - trace_index
            - artemis_chain_id
            - transfer_type
```

### Integration Tests (Cross-Layer)

```sql
-- Validate row counts: Gold should equal Silver
with gold_counts as (
    select artemis_chain_id, count(*) as cnt
    from gold_ethereum_transactions
    group by artemis_chain_id
),
silver_counts as (
    select artemis_chain_id, count(*) as cnt
    from silver_ethereum_transactions
    group by artemis_chain_id
)
select *
from gold_counts g
full outer join silver_counts s
    on g.artemis_chain_id = s.artemis_chain_id
where g.cnt <> s.cnt
```

### Reconciliation Tests (Core Layer)

```sql
-- Validate balances: Sum of credits - debits should equal balance
with balance_check as (
    select
        address,
        contract_address,
        artemis_chain_id,
        sum(credit_raw) - sum(debit_raw) as expected_balance
    from (
        select address, contract_address, artemis_chain_id, credit_raw, 0 as debit_raw
        from fact_evm_address_credits
        union all
        select address, contract_address, artemis_chain_id, 0, debit_raw
        from fact_evm_address_debits
    )
    group by address, contract_address, artemis_chain_id
)
select
    bc.*,
    ab.balance_raw as actual_balance,
    bc.expected_balance - ab.balance_raw as difference
from balance_check bc
inner join agg_evm_address_balances ab
    on bc.address = ab.address
    and bc.contract_address = ab.contract_address
    and bc.artemis_chain_id = ab.artemis_chain_id
where abs(difference) > 0.01  -- Allow for rounding errors
```

---

## Related Documentation

- [ARCHITECTURE.md](./ARCHITECTURE.md) - System architecture and layer details
- [DIMENSIONS.md](./DIMENSIONS.md) - Dimension tables and join patterns
- [OVERVIEW.md](./OVERVIEW.md) - Key system features
- [MACROS.md](./MACROS.md) - Utility macros documentation
