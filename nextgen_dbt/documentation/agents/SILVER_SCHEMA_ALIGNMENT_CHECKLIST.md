# Silver Layer Schema Alignment Checklist

**Purpose:** Ensure a chain's Silver layer schemas match the reference chain's (e.g., Ethereum) Silver layer schemas exactly, enabling `SELECT *` operations in the unified layer (`chains/evm/all/`).

**Example:** This document uses Kaia as an example, but the checklist applies to all chains.

**Critical Requirement:** All columns must match in:
- ✅ Column names (exact match)
- ✅ Column order (exact match)
- ✅ Data types (exact match)
- ✅ Nullability (exact match)

---

## Overview

**Schema Alignment Layer:** SILVER  
**Why Silver?** Gold is a view over Silver, so schemas must be aligned in Silver. The unified layer uses `SELECT *` from Gold, which requires perfect schema alignment.

**Reference Implementation:** `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/`

---

## 1. Blocks Schema Alignment

### Required Columns (Exact Order)

| # | Column Name | Data Type | Nullable | Notes |
|---|-------------|-----------|----------|-------|
| 1 | `block_number` | `number(38,0)` | NO | Primary key |
| 2 | `block_hash` | `varchar(16777216)` | NO | Lowercased in Bronze |
| 3 | `block_timestamp` | `timestamp_ntz(9)` | NO | UTC timestamp |
| 4 | `block_date` | `date` | NO | Computed in Bronze, carried forward |
| 5 | `network` | `varchar(7)` | YES | May be null for Kaia |
| 6 | `tx_count` | `number(18,0)` | YES | May be null for Kaia (compute in downstream) |
| 7 | `size` | `number(38,0)` | YES | Block size in bytes |
| 8 | `miner` | `varchar(16777216)` | YES | Lowercased in Bronze |
| 9 | `mix_hash` | `varchar(16777216)` | YES | May be null for Kaia |
| 10 | `extra_data` | `varchar(16777216)` | YES | May be null for Kaia |
| 11 | `parent_hash` | `varchar(16777216)` | YES | Lowercased in Bronze |
| 12 | `gas_used` | `number(38,0)` | YES | Total gas consumed |
| 13 | `gas_limit` | `number(38,0)` | YES | Maximum gas allowed |
| 14 | `base_fee_per_gas` | `number(38,0)` | YES | Base fee in wei |
| 15 | `blob_gas_used` | `number(38,0)` | YES | May be null (EIP-4844 not applicable) |
| 16 | `excess_blob_gas` | `number(38,0)` | YES | May be null (EIP-4844 not applicable) |
| 17 | `difficulty` | `number(38,0)` | YES | Mining difficulty |
| 18 | `sha3_uncles` | `varchar(16777216)` | YES | May be null for Kaia |
| 19 | `uncle_blocks` | `variant` | YES | May be null for Kaia |
| 20 | `nonce` | `varchar(16777216)` | YES | Dune provides as hex string |
| 21 | `receipts_root` | `varchar(16777216)` | YES | Lowercased in Bronze |
| 22 | `state_root` | `varchar(16777216)` | YES | Lowercased in Bronze |
| 23 | `transactions_root` | `varchar(16777216)` | YES | Lowercased in Bronze |
| 24 | `logs_bloom` | `varchar(16777216)` | YES | May be null for Kaia |
| 25 | `parent_beacon_block_root` | `varchar(16777216)` | YES | May be null (not applicable) |
| 26 | `withdrawals` | `variant` | YES | May be null for Kaia |
| 27 | `withdrawals_root` | `varchar(16777216)` | YES | May be null for Kaia |
| 28 | `requests_hash` | `varchar(16777216)` | YES | May be null for Kaia |
| 29 | `builder_name` | `varchar(16777216)` | YES | Builder enrichment (if applicable) |
| 30 | `builder_censors` | `varchar(16777216)` | YES | Builder enrichment (if applicable) |
| 31 | `builder_entity` | `varchar(16777216)` | YES | Builder enrichment (if applicable) |
| 32 | `builder_category` | `varchar(16777216)` | YES | Builder enrichment (if applicable) |
| 33 | `block_burn` | `number(38,0)` | YES | **COMPUTED:** `gas_used * base_fee_per_gas` |
| 34 | `artemis_chain_id` | `varchar(16777216)` | NO | From `dim_chains` (Bronze) |
| 35 | `vm_type` | `varchar(16777216)` | NO | From `dim_chains` (Bronze) |
| 36 | `source_system` | `varchar(16777216)` | YES | 'dune' for Kaia |
| 37 | `ingested_at` | `timestamp_ntz(9)` | YES | From Bronze |
| 38 | `updated_at` | `timestamp_ntz(9)` | YES | `current_timestamp` (recomputed) |
| 39 | `source_row_hash` | `varchar(32)` | YES | From Bronze (MD5 hash) |

### Key Differences from Bronze

1. **Removed:** `fact_blocks_id` (not needed in Silver)
2. **Added:** `block_burn` (computed metric: `gas_used * base_fee_per_gas`)
3. **Updated:** `updated_at` is recomputed (not carried forward from Bronze)

### Validation Checklist

- [ ] All 39 columns present in exact order
- [ ] `block_burn` computed as `gas_used * base_fee_per_gas`
- [ ] `updated_at` uses `current_timestamp::timestamp_ntz`
- [ ] Builder enrichment columns present (even if null for Kaia)
- [ ] All nullable columns match Ethereum's nullability
- [ ] `artemis_chain_id` and `vm_type` are NOT NULL

---

## 2. Events Schema Alignment

### Required Columns (Exact Order)

| # | Column Name | Data Type | Nullable | Notes |
|---|-------------|-----------|----------|-------|
| 1 | `block_number` | `number(38,0)` | NO | |
| 2 | `block_timestamp` | `timestamp_ntz(9)` | NO | UTC timestamp |
| 3 | `block_date` | `date` | NO | Computed in Bronze, carried forward |
| 4 | `transaction_hash` | `varchar(16777216)` | NO | Part of unique key |
| 5 | `transaction_index` | `number(38,0)` | YES | Standardized naming (from `tx_position` in Bronze) |
| 6 | `event_index` | `number(38,0)` | NO | Part of unique key |
| 7 | `contract_address` | `varchar(16777216)` | YES | Lowercased in Bronze |
| 8 | `topics` | `variant` | YES | Array of topic values |
| 9 | `topic_0` | `varchar(16777216)` | YES | Event signature hash |
| 10 | `topic_1` | `varchar(16777216)` | YES | First indexed parameter |
| 11 | `topic_2` | `varchar(16777216)` | YES | Second indexed parameter |
| 12 | `topic_3` | `varchar(16777216)` | YES | Third indexed parameter |
| 13 | `data` | `varchar(16777216)` | YES | Non-indexed event parameters |
| 14 | `event_removed` | `boolean` | YES | Always false for Dune (no reorg tracking) |
| 15 | `origin_function_signature` | `varchar(16777216)` | YES | ⚠️ Always NULL for Dune/Goldsky (only Flipside provides) |
| 16 | `tx_succeeded` | `boolean` | YES | ⚠️ Always NULL for Dune/Goldsky events (not used in Core) |
| 17 | `topic_data` | `varchar(16777216)` | YES | Computed in Bronze |
| 18 | `tx_from_address` | `varchar(16777216)` | YES | **From Bronze** (provider-specific: Dune/Flipside in RAW, Goldsky from Silver join) |
| 19 | `tx_to_address` | `varchar(16777216)` | YES | **From Bronze** (provider-specific: Dune/Flipside in RAW, Goldsky from Silver join) |
| 20 | `artemis_chain_id` | `varchar(16777216)` | NO | From `dim_chains` (Bronze) |
| 21 | `vm_type` | `varchar(16777216)` | NO | From `dim_chains` (Bronze) |
| 22 | `source_system` | `varchar(16777216)` | YES | 'dune' for Kaia, 'flipside' for Ethereum, 'goldsky' for Abstract |
| 23 | `ingested_at` | `timestamp_ntz(9)` | YES | From Bronze |
| 24 | `source_row_hash` | `varchar(32)` | YES | **From Bronze** (Dune/Flipside) OR **Recomputed** (Goldsky Silver join) |
| 25 | `updated_at` | `timestamp_ntz(9)` | YES | `current_timestamp` (recomputed) |

### Key Differences from Bronze

1. **Removed:** `fact_event_logs_id` (not needed in Silver)
2. **Renamed:** `tx_position` → `transaction_index` (standardized naming)
3. **Updated:** `updated_at` is recomputed
4. **Provider-Specific:** Transaction address handling varies by provider (see below)

### Provider-Based Transaction Address Pattern ✅ **CURRENT IMPLEMENTATION**

#### **Flipside (Ethereum)**
- ✅ **NO JOIN NEEDED** - Transaction addresses provided in RAW as `origin_from_address`/`origin_to_address`
- ✅ **Bronze**: Renames to `tx_from_address`/`tx_to_address`
- ✅ **Silver**: Simple pass-through from Bronze
- ✅ **Hash**: Computed in Bronze, carried forward to Silver

```sql
-- Silver: Simple pass-through (NO JOIN)
select
    block_number,
    block_timestamp,
    -- ... other columns ...
    origin_function_signature,  -- Flipside provides (has data)
    tx_succeeded,  -- Flipside provides (has data) - NOTE: Not used in Core
    topic_data,
    tx_from_address,  -- From Bronze (renamed from origin_from_address)
    tx_to_address,  -- From Bronze (renamed from origin_to_address)
    -- ... metadata ...
    source_row_hash  -- From Bronze (no recomputation)
from {{ ref("bronze_ethereum_events") }}
```

#### **Dune (Kaia)**
- ✅ **NO JOIN NEEDED** - Transaction addresses provided in RAW logs as `TX_FROM_HEX`/`TX_TO_HEX`
- ✅ **Bronze**: Renames to `tx_from_address`/`tx_to_address`
- ✅ **Silver**: Simple pass-through from Bronze
- ✅ **Hash**: Computed in Bronze (WITHOUT tx addresses - immutable), carried forward to Silver

```sql
-- Silver: Simple pass-through (NO JOIN)
select
    block_number,
    block_timestamp,
    -- ... other columns ...
    null as origin_function_signature,  -- Dune doesn't provide (schema alignment)
    null as tx_succeeded,  -- Dune doesn't provide (schema alignment)
    topic_data,
    tx_from_address,  -- From Bronze (renamed from TX_FROM_HEX)
    tx_to_address,  -- From Bronze (renamed from TX_TO_HEX)
    -- ... metadata ...
    source_row_hash  -- From Bronze (no recomputation)
from {{ ref("bronze_kaia_events") }}
```

#### **Goldsky (Abstract)**
- ⚠️ **JOIN REQUIRED** - Transaction addresses NOT in RAW logs
- ✅ **Bronze**: No transaction address fields, sets `origin_function_signature`/`tx_succeeded` to NULL
- ✅ **Silver**: Joins to transactions to enrich with `tx_from_address`/`tx_to_address`
- ✅ **Hash**: Computed in Bronze (events only), recomputed in Silver to include tx addresses

```sql
-- Silver: Join to transactions (GOLDSKY ONLY)
with bronze_events as (
    select * from {{ ref("bronze_abstract_events") }}
    where {{ date_based_incremental_filter(...) }}
)

select
    e.block_number,
    e.block_timestamp,
    -- ... other columns ...
    null as origin_function_signature,  -- Goldsky doesn't provide (schema alignment)
    null as tx_succeeded,  -- Goldsky doesn't provide (schema alignment)
    e.topic_data,
    lower(t.from_address) as tx_from_address,  -- From Silver join
    lower(t.to_address) as tx_to_address,  -- From Silver join
    -- ... metadata ...
    md5(concat_ws('|',
        e.source_row_hash,  -- Bronze hash
        coalesce(lower(t.from_address), ''),
        coalesce(lower(t.to_address), '')
    )) as source_row_hash  -- Recomputed with enrichment
from bronze_events e
inner join {{ ref("silver_abstract_transactions") }} t
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

### Key Takeaway

**Current State (2025-12-30)**:
- ✅ **Flipside/Dune**: Simple pass-through in Silver (NO join, NO hash recomputation)
- ✅ **Goldsky**: Join in Silver with hash recomputation (provider limitation)
- ✅ **Standardized Naming**: All chains use `tx_from_address`/`tx_to_address` (removed legacy `origin_*` naming)

### Validation Checklist

- [ ] All 25 columns present in exact order (reduced from 28 - removed bronze_source_row_hash, origin_from/to_address)
- [ ] `tx_from_address` and `tx_to_address` in correct positions (columns 18-19)
- [ ] `origin_function_signature` set to NULL for Dune/Goldsky (column 15)
- [ ] `tx_succeeded` set to NULL for Dune/Goldsky events (column 16)
- [ ] Provider-specific pattern implemented:
  - [ ] **Flipside**: Simple pass-through, no join, no hash recomputation
  - [ ] **Dune**: Simple pass-through, no join, no hash recomputation
  - [ ] **Goldsky**: Join in Silver, hash recomputation with tx addresses
- [ ] All addresses lowercased (done in RAW/Bronze or Silver join)
- [ ] `transaction_index` used (not `tx_position`)

---

## 3. Transactions Schema Alignment

### Required Columns (Exact Order)

| # | Column Name | Data Type | Nullable | Notes |
|---|-------------|-----------|----------|-------|
| 1 | `block_number` | `number(38,0)` | NO | |
| 2 | `block_timestamp` | `timestamp_ntz(9)` | NO | UTC timestamp |
| 3 | `block_date` | `date` | NO | Computed in Bronze, carried forward |
| 4 | `transaction_hash` | `varchar(16777216)` | NO | Primary key |
| 5 | `from_address` | `varchar(16777216)` | NO | Lowercased in Bronze |
| 6 | `to_address` | `varchar(16777216)` | YES | Lowercased in Bronze |
| 7 | `origin_function_signature` | `varchar(16777216)` | YES | First 4 bytes of input_data |
| 8 | `value` | `float` | YES | Native token units (KLAY), converted from Wei |
| 9 | `value_precise_raw` | `varchar(16777216)` | YES | String preserving exact precision |
| 10 | `value_precise` | `varchar(16777216)` | YES | String for human readability |
| 11 | `tx_fee` | `float` | YES | Computed in Bronze: `gas_used * effective_gas_price / 1e9` |
| 12 | `tx_fee_precise` | `varchar(16777216)` | YES | Computed in Bronze |
| 13 | `tx_succeeded` | `boolean` | YES | Transaction success flag |
| 14 | `tx_type` | `number(38,0)` | YES | 0=Legacy, 1=AccessList, 2=DynamicFee |
| 15 | `nonce` | `number(38,0)` | YES | Sequential counter |
| 16 | `transaction_index` | `number(38,0)` | YES | Standardized naming (from `tx_position` in Bronze) |
| 17 | `input_data` | `varchar(16777216)` | YES | Encoded function call data |
| 18 | `gas_price` | `float` | YES | Price per gas in Gwei |
| 19 | `effective_gas_price` | `float` | YES | Actual price paid (EIP-1559) |
| 20 | `gas_used` | `number(38,0)` | YES | Actual gas consumed |
| 21 | `gas_limit` | `number(38,0)` | YES | Maximum gas allowed |
| 22 | `cumulative_gas_used` | `number(38,0)` | YES | Running total (computed in Bronze) |
| 23 | `max_fee_per_gas` | `float` | YES | Maximum fee (EIP-1559), in Gwei |
| 24 | `max_priority_fee_per_gas` | `float` | YES | Maximum tip (EIP-1559), in Gwei |
| 25 | `blob_versioned_hashes` | `variant` | YES | May be null (EIP-4844 not applicable) |
| 26 | `max_fee_per_blob_gas` | `float` | YES | May be null (EIP-4844 not applicable) |
| 27 | `blob_gas_used` | `varchar(16777216)` | YES | May be null (EIP-4844 not applicable) |
| 28 | `blob_gas_price` | `float` | YES | May be null (EIP-4844 not applicable) |
| 29 | `y_parity` | `number(38,0)` | YES | May be null (not provided by Dune) |
| 30 | `access_list` | `variant` | YES | May be null (not provided by Dune) |
| 31 | `authorization_list` | `variant` | YES | May be null (not provided by Dune) |
| 32 | `r` | `varchar(16777216)` | YES | May be null (not provided by Dune) |
| 33 | `s` | `varchar(16777216)` | YES | May be null (not provided by Dune) |
| 34 | `v` | `number(38,0)` | YES | May be null (not provided by Dune) |
| 35 | `fallback_price` | `float` | YES | Genesis transaction fallback price (may be null) |
| 36 | `l1_fee` | `float` | YES | L1 fee for L2 chains (NULL for L1 chains). Used in revenue: fees = (gas_price * gas_used) + l1_fee |
| 37 | `l1_transaction_metadata` | `variant` | YES | L1 transaction metadata JSON for L2 chains (NULL for L1 chains). Contains: l1_gas_used, l1_gas_price, l1_fee_scalar, l1_block_number, l1_base_fee_scalar, l1_blob_base_fee, l1_blob_base_fee_scalar |
| 38 | `artemis_chain_id` | `varchar(16777216)` | NO | From `dim_chains` (Bronze) |
| 39 | `vm_type` | `varchar(16777216)` | NO | From `dim_chains` (Bronze) |
| 40 | `source_system` | `varchar(16777216)` | YES | 'dune' for Kaia |
| 41 | `ingested_at` | `timestamp_ntz(9)` | YES | From Bronze |
| 42 | `updated_at` | `timestamp_ntz(9)` | YES | `current_timestamp` (recomputed) |
| 43 | `source_row_hash` | `varchar(32)` | YES | From Bronze (MD5 hash) |

### Key Differences from Bronze

1. **Removed:** `fact_transactions_id` (not needed in Silver)
2. **Renamed:** `tx_position` → `transaction_index` (standardized naming)
3. **UNION ALL:** Combines regular transactions + genesis transactions (if applicable)
4. **Updated:** `updated_at` is recomputed

### Genesis Transactions (If Applicable)

**Note:** Kaia may not have genesis transactions like Ethereum. If not applicable, skip the UNION ALL and only select from `bronze_kaia_transactions`.

**If Genesis Transactions Exist:**
```sql
with bronze_transactions as (
    select * from {{ ref("bronze_kaia_transactions") }}
    where {{ incremental_processing(...) }}
),
bronze_genesis as (
    select * from {{ ref("bronze_kaia_genesis_transactions") }}
    where {{ incremental_processing(...) }}
),
unified_txns as (
    select * from bronze_transactions
    union all
    select * from bronze_genesis
)
```

### Validation Checklist

- [ ] All 43 columns present in exact order
- [ ] `transaction_index` used (not `tx_position`)
- [ ] Genesis transactions handled (if applicable)
- [ ] `fallback_price` included (even if null for non-genesis)
- [ ] `updated_at` uses `current_timestamp::timestamp_ntz`
- [ ] All nullable columns match Ethereum's nullability

---

## 4. Traces Schema Alignment

### Required Columns (Exact Order)

| # | Column Name | Data Type | Nullable | Notes |
|---|-------------|-----------|----------|-------|
| 1 | `block_number` | `number(38,0)` | NO | |
| 2 | `block_timestamp` | `timestamp_ntz(9)` | NO | UTC timestamp |
| 3 | `block_date` | `date` | NO | Computed in Bronze, carried forward |
| 4 | `transaction_hash` | `varchar(16777216)` | NO | Part of unique key |
| 5 | `transaction_index` | `number(38,0)` | YES | Standardized naming (from `tx_position` in Bronze) |
| 6 | `trace_index` | `number(19,0)` | NO | Part of unique key |
| 7 | `from_address` | `varchar(16777216)` | YES | Lowercased in Bronze |
| 8 | `to_address` | `varchar(16777216)` | YES | Lowercased in Bronze |
| 9 | `input` | `varchar(16777216)` | YES | Function call data |
| 10 | `output` | `varchar(16777216)` | YES | Execution output |
| 11 | `type` | `varchar(16777216)` | YES | CALL, DELEGATECALL, etc. |
| 12 | `identifier` | `varchar(16777216)` | YES | **MAPPED:** From `trace_address` in Bronze |
| 13 | `sub_traces` | `number(18,0)` | YES | Count of child traces |
| 14 | `value` | `float` | YES | Native token units (KLAY), converted from Wei |
| 15 | `value_precise_raw` | `varchar(16777216)` | YES | String preserving exact precision |
| 16 | `value_precise` | `varchar(16777216)` | YES | String for human readability |
| 17 | `value_hex` | `varchar(16777216)` | YES | Hexadecimal representation |
| 18 | `gas` | `number(38,0)` | YES | Gas allocated |
| 19 | `gas_used` | `number(38,0)` | YES | Gas consumed |
| 20 | `tx_from_address` | `varchar(16777216)` | YES | **From Bronze** (provider-specific: Dune/Flipside in RAW) |
| 21 | `tx_to_address` | `varchar(16777216)` | YES | **From Bronze** (provider-specific: Dune/Flipside in RAW) |
| 22 | `origin_function_signature` | `varchar(16777216)` | YES | ⚠️ Always NULL for Dune (only Flipside provides) |
| 23 | `trace_succeeded` | `boolean` | YES | Trace success flag |
| 24 | `error_reason` | `varchar(16777216)` | YES | Technical error reason |
| 25 | `revert_reason` | `varchar(16777216)` | YES | Human-readable revert message |
| 26 | `tx_succeeded` | `boolean` | YES | Transaction success flag (Dune provides in RAW traces) |
| 27 | `artemis_chain_id` | `varchar(16777216)` | NO | From `dim_chains` (Bronze) |
| 28 | `vm_type` | `varchar(16777216)` | NO | From `dim_chains` (Bronze) |
| 29 | `source_system` | `varchar(16777216)` | YES | 'dune' for Kaia, 'flipside' for Ethereum |
| 30 | `ingested_at` | `timestamp_ntz(9)` | YES | From Bronze |
| 31 | `updated_at` | `timestamp_ntz(9)` | YES | `current_timestamp` (recomputed) |
| 32 | `source_row_hash` | `varchar(32)` | YES | From Bronze (MD5 hash) |

### Key Differences from Bronze

1. **Removed:** `fact_traces_id` (not needed in Silver)
2. **Renamed:** `tx_position` → `transaction_index` (standardized naming)
3. **Renamed:** `trace_address` → `identifier` (VM-agnostic naming)
4. **Updated:** `updated_at` is recomputed

### Validation Checklist

- [ ] All 32 columns present in exact order
- [ ] `transaction_index` used (not `tx_position`)
- [ ] `identifier` used (not `trace_address`)
- [ ] `tx_from_address` and `tx_to_address` in correct positions (columns 20-21)
- [ ] `origin_function_signature` set to NULL for Dune (column 22, only Flipside provides)
- [ ] `updated_at` uses `current_timestamp::timestamp_ntz`
- [ ] All nullable columns match Ethereum's nullability
- [ ] **NO JOIN NEEDED** for Dune/Flipside - tx addresses already in Bronze (from RAW)

---

## Common Requirements Across All Models

### 1. Incremental Strategy

**All Silver models must use:**
```sql
{{ config(
    materialized="incremental",
    incremental_strategy="merge",
    merge_exclude_columns=["<unique_key_columns>", "ingested_at"],
    cluster_by=["block_date"],
    database="SILVER",
    schema="KAIA"
) }}
```

### 2. Incremental Filtering

**Two-stage filtering:**
1. **Date-based filter** on Bronze source (3-day lookback):
   ```sql
   where {{ incremental_processing(
       date_column='block_date',
       lookback_days=3
   ) }}
   ```

2. **Hash-based filter** on output (change detection):
   ```sql
   where {{ hash_based_incremental_filter(
       <unique_key_columns>,
       hash_column='source_row_hash'
   ) }}
   ```

### 3. Metadata Columns

**All models must include:**
- `artemis_chain_id` (NOT NULL, from `dim_chains`)
- `vm_type` (NOT NULL, from `dim_chains`)
- `source_system` ('dune' for Kaia)
- `ingested_at` (from Bronze, never changes)
- `updated_at` (`current_timestamp`, recomputed)
- `source_row_hash` (MD5 hash for change detection)

### 4. Column Naming Standardization

**Standardized names (not provider-specific):**
- `transaction_hash` (not `tx_hash`)
- `transaction_index` (not `tx_position`)
- `identifier` for traces (not `trace_address`)

---

## Validation Steps

### Step 1: Schema Comparison

Run this query to compare Kaia Silver schema to Ethereum Silver schema:

```sql
-- Compare column names and order
SELECT 
    'silver_kaia_blocks' as kaia_table,
    'silver_ethereum_blocks' as ethereum_table,
    LISTAGG(column_name, ', ' ORDER BY ordinal_position) as kaia_columns
FROM INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'SILVER'
  AND table_name = 'SILVER_KAIA_BLOCKS'
GROUP BY table_name

UNION ALL

SELECT 
    'silver_ethereum_blocks' as kaia_table,
    'silver_ethereum_blocks' as ethereum_table,
    LISTAGG(column_name, ', ' ORDER BY ordinal_position) as ethereum_columns
FROM INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'SILVER'
  AND table_name = 'SILVER_ETHEREUM_BLOCKS'
GROUP BY table_name;
```

### Step 2: Data Type Comparison

```sql
-- Compare data types
SELECT 
    k.column_name,
    k.data_type as kaia_type,
    e.data_type as ethereum_type,
    CASE WHEN k.data_type = e.data_type THEN 'MATCH' ELSE 'MISMATCH' END as status
FROM INFORMATION_SCHEMA.COLUMNS k
INNER JOIN INFORMATION_SCHEMA.COLUMNS e
    ON k.column_name = e.column_name
    AND k.ordinal_position = e.ordinal_position
WHERE k.table_schema = 'SILVER'
  AND k.table_name = 'SILVER_KAIA_BLOCKS'
  AND e.table_schema = 'SILVER'
  AND e.table_name = 'SILVER_ETHEREUM_BLOCKS'
ORDER BY k.ordinal_position;
```

### Step 3: Test UNION ALL

```sql
-- Test that SELECT * works (should not error)
SELECT * FROM SILVER.ETHEREUM.silver_ethereum_blocks
UNION ALL
SELECT * FROM SILVER.KAIA.silver_kaia_blocks
LIMIT 0;  -- Just test schema compatibility, no data
```

### Step 4: Row Count Validation

```sql
-- Verify data is flowing through
SELECT 
    'blocks' as model,
    COUNT(*) as kaia_rows,
    (SELECT COUNT(*) FROM SILVER.ETHEREUM.silver_ethereum_blocks) as ethereum_rows
FROM SILVER.KAIA.silver_kaia_blocks

UNION ALL

SELECT 
    'events' as model,
    COUNT(*) as kaia_rows,
    (SELECT COUNT(*) FROM SILVER.ETHEREUM.silver_ethereum_events) as ethereum_rows
FROM SILVER.KAIA.silver_kaia_events

UNION ALL

SELECT 
    'transactions' as model,
    COUNT(*) as kaia_rows,
    (SELECT COUNT(*) FROM SILVER.ETHEREUM.silver_ethereum_transactions) as ethereum_rows
FROM SILVER.KAIA.silver_kaia_transactions

UNION ALL

SELECT 
    'traces' as model,
    COUNT(*) as kaia_rows,
    (SELECT COUNT(*) FROM SILVER.ETHEREUM.silver_ethereum_traces) as ethereum_rows
FROM SILVER.KAIA.silver_kaia_traces;
```

---

## Implementation Checklist

### Pre-Implementation

- [ ] Review Ethereum Silver implementation for all 4 models
- [ ] Understand enrichment logic (especially events)
- [ ] Identify Kaia-specific differences (genesis transactions, builder enrichment, etc.)
- [ ] Plan how to handle null columns (Dune doesn't provide some fields)

### During Implementation

- [ ] Create `silver_kaia_blocks.sql` with exact column order
- [ ] Create `silver_kaia_events.sql` with transactions join and hash recomputation
- [ ] Create `silver_kaia_transactions.sql` (with/without genesis UNION ALL)
- [ ] Create `silver_kaia_traces.sql` with `identifier` mapping
- [ ] Create `schema.yml` matching Ethereum's schema exactly
- [ ] Test incremental loading (3-day lookback + hash-based filtering)

### Post-Implementation

- [ ] Run schema comparison queries (Step 1-2)
- [ ] Test UNION ALL compatibility (Step 3)
- [ ] Verify row counts (Step 4)
- [ ] Test incremental runs
- [ ] Verify `artemis_chain_id` and `vm_type` are NOT NULL
- [ ] Verify `updated_at` is recomputed (not carried forward)
- [ ] Verify events enrichment (tx_to_address, tx_from_address)
- [ ] Verify hash recomputation for events

---

## Reference Files

**Ethereum Silver Implementation:**
- `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/silver_ethereum_blocks.sql`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/silver_ethereum_events.sql`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/silver_ethereum_transactions.sql`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/silver_ethereum_traces.sql`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/schema.yml`

**Unified Layer (Target Consumer):**
- `nextgen_dbt/models/chains/evm/all/fact_evm_blocks.sql`
- `nextgen_dbt/models/chains/evm/all/fact_evm_events.sql`
- `nextgen_dbt/models/chains/evm/all/fact_evm_transactions.sql`
- `nextgen_dbt/models/chains/evm/all/fact_evm_traces.sql`

---

## Notes

1. **Builder Enrichment:** Kaia may not have builder enrichment like Ethereum. Include the columns (set to null) to maintain schema alignment.

2. **Genesis Transactions:** Kaia may not have genesis transactions. If not applicable, skip the UNION ALL in transactions model.

3. **Null Columns:** Many columns will be null for Kaia (e.g., `blob_gas_used`, `parent_beacon_block_root`). This is expected and acceptable - the schema must still match.

4. **Hash Recomputation:** Events model must recompute `source_row_hash` to include `tx_to_address` and `tx_from_address`. This is critical for change detection.

5. **Column Order:** Column order is critical! The unified layer uses `SELECT *`, so column order must match exactly.

---

**Last Updated:** 2025-12-30
**Status:** ✅ Implemented for Ethereum (Flipside), Kaia (Dune), Abstract (Goldsky)

## Recent Updates (2025-12-30)

### Transaction Address Standardization
- ✅ Removed legacy `origin_from_address`/`origin_to_address` naming
- ✅ Standardized to `tx_from_address`/`tx_to_address` across all chains
- ✅ Implemented provider-based enrichment pattern:
  - **Flipside**: Rename in Bronze (provided in RAW)
  - **Dune**: Rename in Bronze (provided in RAW)
  - **Goldsky**: Join in Silver (not in RAW)

### Field Simplification
- ✅ Set `origin_function_signature` to NULL for Dune/Goldsky (only Flipside provides)
- ✅ Set `tx_succeeded` to NULL for Dune/Goldsky events (not used in Core)
- ✅ Removed unnecessary joins in Bronze layer (improved performance)
- ✅ Simplified Silver to pass-through for Dune/Flipside (no join, no hash recomputation)

