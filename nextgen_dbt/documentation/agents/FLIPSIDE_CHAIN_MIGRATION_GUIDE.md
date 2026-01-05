# Flipside Chain Migration Guide

## Overview

This guide provides Flipside-specific patterns for migrating chains to the NextGen DBT architecture. Flipside is the **reference provider** - most patterns are standard EVM. The main differences are:
- Gas prices in **Gwei** (need × 1e9 conversion)
- Transaction addresses provided as `origin_from_address`/`origin_to_address` in events
- `origin_function_signature` provided in events
- Genesis transactions in separate table (Ethereum specific)

**Reference Implementation**: Ethereum (Flipside) - `nextgen_dbt/models/chains/evm/ethereum/flipside/`

---

## Key Characteristics

### 1. Data Format

**Source Schema**: Provider-specific external tables/views
- Ethereum: External tables in dedicated database
- Column naming: Mixed case, standard names (`tx_hash`, `block_number`, `origin_from_address`)

**Timestamps**: Already in UTC (no conversion needed)

**Data Types**:
- Addresses: Mixed case (normalize to lowercase in Bronze)
- Values: Float for value fields
- Gas prices: **Gwei** (1e9) - **MUST convert to Wei**
- Nonce: Already numeric (no hex conversion)
- Transaction types: Already numeric (0, 1, 2)

### 2. Flipside Advantages

✅ **Standard format** - Most chains follow Flipside patterns
✅ **No timezone conversion** - Already UTC
✅ **Numeric transaction types** - No parsing needed
✅ **Transaction addresses in events** - Provided as `origin_from_address`/`origin_to_address`
✅ **origin_function_signature** - Available in events
✅ **Signature fields** - r, s, v, y_parity available (Ethereum)

### 3. Flipside Considerations

⚠️ **Gas price conversion required** - Gwei → Wei (× 1e9)
⚠️ **Block date computation required** - Not pre-computed (unlike Dune)
⚠️ **Genesis transactions** - Separate table (Ethereum specific, may not apply to other chains)

---

## Critical Bronze Transformations

### Gas Price Conversion (Gwei → Wei)

**CRITICAL**: Flipside provides gas prices in **Gwei** (1e9), must convert to **Wei** (1e18):

```sql
-- Gas price conversion (Gwei → Wei)
rt.gas_price * 1e9 as gas_price,
rt.max_fee_per_gas * 1e9 as max_fee_per_gas,
rt.max_priority_fee_per_gas * 1e9 as max_priority_fee_per_gas,
coalesce(rt.max_fee_per_gas, rt.gas_price) * 1e9 as effective_gas_price
```

**Why**: To match Dune/Goldsky which provide in Wei. Standardizes across providers.

**Reference**: See `bronze_ethereum_transactions.sql` for complete implementation.

### Block Date Computation

**Required**: Compute `block_date` from `block_timestamp`:

```sql
-- Compute block_date (not provided by Flipside)
rt.block_timestamp::date as block_date
```

**Note**: Dune provides `BLOCK_DATE` directly. Flipside requires computation in Bronze.

### Transaction Addresses in Events

**Pattern**: Rename Flipside columns to standardized names:

```sql
-- Bronze events: Rename transaction addresses
lower(re.origin_from_address)::varchar(16777216) as tx_from_address,
lower(re.origin_to_address)::varchar(16777216) as tx_to_address,

-- Keep origin_function_signature (Flipside provides)
re.origin_function_signature::varchar(16777216) as origin_function_signature
```

**Result**: Silver layer is simple pass-through (no join needed, unlike Goldsky).

### Address Normalization

**Standard pattern** (all providers):

```sql
-- Normalize all addresses to lowercase
lower(rt.from_address)::varchar(16777216) as from_address,
lower(rt.to_address)::varchar(16777216) as to_address,
lower(rt.contract_address)::varchar(16777216) as contract_address
```

### Nonce (Blocks)

**No conversion needed** - Already numeric:

```sql
-- Blocks nonce - already numeric
rb.nonce::varchar(16777216) as nonce  -- Keep as varchar for schema alignment
```

**Note**: Unlike Dune (hex without 0x) and Goldsky (hex with 0x), Flipside is already numeric.

### Transaction Type

**No parsing needed** - Already numeric:

```sql
-- Transaction type - already numeric (0, 1, 2)
rt.type::number(38,0) as tx_type
```

**Note**: Unlike Dune which provides strings ('TxTypeLegacyTransaction' → 0).

---

## Silver Layer Patterns

### Events (Simple Pass-Through)

**No join needed** - Transaction addresses already in Bronze:

```sql
select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    transaction_index,
    event_index,
    contract_address,
    topics,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    event_removed,
    origin_function_signature,  -- Already in Bronze (Flipside provides)
    tx_succeeded,  -- Flipside provides
    topic_data,
    tx_from_address,  -- Already in Bronze (renamed from origin_from_address)
    tx_to_address,  -- Already in Bronze (renamed from origin_to_address)
    artemis_chain_id,
    vm_type,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash  -- From Bronze, no recomputation needed
from {{ ref("bronze_{chain}_events") }}

{% if is_incremental() %}
    where {{ incremental_processing(
        date_column='block_date',
        lookback_days=3
    ) }}
    and {{ hash_based_incremental_filter(
        ['transaction_hash', 'event_index'],
        hash_column='source_row_hash'
    ) }}
{% endif %}
```

**Key Point**: Simple pass-through, unlike Goldsky which requires join to transactions.

### Transactions with Genesis (Ethereum Pattern)

**If chain has genesis transactions** (like Ethereum):

```sql
with bronze_transactions as (
    select * from {{ ref("bronze_{chain}_transactions") }}
    {% if is_incremental() %}
        where {{ incremental_processing(
            date_column='block_date',
            lookback_days=3
        ) }}
    {% endif %}
),

bronze_genesis as (
    select * from {{ ref("bronze_{chain}_genesis_transactions") }}
    {% if is_incremental() %}
        where {{ incremental_processing(
            date_column='block_date',
            lookback_days=3
        ) }}
    {% endif %}
),

unified_txns as (
    select * from bronze_transactions
    union all
    select * from bronze_genesis
)

select * from unified_txns
{% if is_incremental() %}
    where {{ hash_based_incremental_filter(
        'transaction_hash',
        hash_column='source_row_hash'
    ) }}
{% endif %}
```

**Note**: Most chains do NOT have genesis transactions. This is Ethereum-specific.

---

## Provider Comparison

| Feature | Flipside | Dune | Goldsky |
|---------|----------|------|---------|
| **Gas Price Units** | Gwei (× 1e9) | Wei (no conversion) | Wei string (string→float) |
| **Timezone** | UTC (no conversion) | LA (convert to UTC) | UTC (no conversion) |
| **Block Date** | Compute in Bronze | Pre-computed | Compute in Bronze |
| **Nonce (Blocks)** | Numeric | Hex WITHOUT 0x | Hex WITH 0x |
| **Transaction Type** | Numeric (0, 1, 2) | String (parse to numeric) | Numeric |
| **TX Addresses in Events** | ✅ Yes (`origin_from_address`) | ✅ Yes (`TX_FROM_HEX`) | ❌ No (join in Silver) |
| **origin_function_signature** | ✅ Yes | ❌ No (NULL pad) | ❌ No (NULL pad) |
| **Signature Fields (r,s,v)** | ✅ Yes (Ethereum) | ❌ No (NULL pad) | ❌ No (NULL pad) |
| **Topics Format** | Individual columns | Individual columns | Comma-separated string |

---

## Migration Checklist

### Bronze Layer Checklist

- [ ] **Gas price conversion** - Multiply by 1e9 (Gwei → Wei)
- [ ] **Block date computation** - Compute from block_timestamp
- [ ] **Address normalization** - LOWER() all address fields
- [ ] **Transaction addresses** - Rename `origin_from_address` → `tx_from_address`
- [ ] **origin_function_signature** - Keep (Flipside provides)
- [ ] **Row hashing** - MD5 of mutable fields
- [ ] **Chain metadata** - Cross join to dim_chains

### Silver Layer Checklist

- [ ] **Simple pass-through** - No join needed for events (tx addresses already in Bronze)
- [ ] **Genesis transactions** - UNION if applicable (Ethereum only)
- [ ] **Schema alignment** - Match Ethereum schema exactly
- [ ] **Preserve source_row_hash** - From Bronze (no recomputation unless enriching)

### Common Issues

**Gas prices off by 1e9**:
- Forgot to multiply by 1e9 in Bronze
- Fix: `gas_price * 1e9`

**Missing origin_function_signature**:
- Not selecting from Bronze
- Fix: Include in Silver SELECT

**Schema mismatch in UNION ALL**:
- Column order doesn't match Ethereum
- Fix: Use SILVER_SCHEMA_ALIGNMENT_CHECKLIST.md

---

## Reference Implementation

**Location**: `nextgen_dbt/models/chains/evm/ethereum/flipside/`

**Key Files**:
- `bronze/bronze_ethereum_transactions.sql` - Gas price conversion, block_date computation
- `bronze/bronze_ethereum_events.sql` - Transaction address renaming
- `bronze/bronze_ethereum_genesis_transactions.sql` - Genesis handling (if applicable)
- `silver/silver_ethereum_transactions.sql` - UNION with genesis
- `silver/silver_ethereum_events.sql` - Simple pass-through (no join)

---

**Document Version**: 2025-12-31
**Purpose**: Flipside provider-specific migration patterns
**Reference Chain**: Ethereum (Flipside)
