# Dune-Specific Simplifications

**Purpose:** Document simplifications available when using Dune as the data provider (vs Flipside)

**Scope:** Applies to all Dune-provided EVM chains

---

## Overview

Dune's logs table includes additional columns that are not available in Flipside's event logs. This significantly simplifies Bronze and Silver layer implementations for all Dune-provided chains.

**Example:** This document uses Kaia as an example, but all simplifications apply to any EVM chain provided by Dune.

---

## Available in Dune (Not in Flipside)

### 1. Gas Prices in Wei (1e18)

**Dune Format:** Gas prices provided in Wei (1e18) directly

**Benefit:**
- ✅ No conversion needed in Bronze layer (unlike Flipside which provides in Gwei)
- ✅ Keep gas prices in Wei throughout the pipeline
- ✅ Only divide by 1e18 when computing `tx_fee` to convert from Wei to native token units

**Comparison:**
- **Flipside (Ethereum):** Provides in Gwei (1e9), converts to Wei in Bronze: `gas_price * 1e9`
- **Dune (All Chains):** Provides in Wei (1e18), use directly: `gas_price` (no conversion)

**Impact:**
- Simpler Bronze layer implementation (no gas price conversion)
- Consistent with blockchain native format (Wei)
- Only conversion needed: `tx_fee = gas_used * effective_gas_price / 1e18` (Wei to native token)

### 2. `BLOCK_DATE` - Pre-computed Date

**Dune Column:** `BLOCK_DATE` (date type)

**Benefit:**
- ✅ No need to compute `block_date` from `block_timestamp` in Bronze
- ✅ Can use directly: `BLOCK_DATE::date as block_date`
- ✅ One less computation step

**Comparison:**
- **Flipside:** Must compute `block_timestamp::date as block_date` in Bronze
- **Dune:** Use `BLOCK_DATE::date as block_date` directly

### 3. `TX_FROM`, `TX_FROM_HEX` - Transaction Sender

**Dune Columns:** `TX_FROM` (uppercase hex), `TX_FROM_HEX` (lowercase hex)

**Benefit:**
- ✅ Transaction sender address already in logs table
- ✅ No need to join to transactions table in Silver to get `tx_from_address`
- ✅ Eliminates join overhead

**Usage:**
```sql
-- RAW layer
lower(TX_FROM_HEX)::varchar(16777216) as tx_from_address

-- Bronze layer
-- Just carry forward from RAW

-- Silver layer
-- Just carry forward from Bronze (no join needed!)
```

### 4. `TX_TO`, `TX_TO_HEX` - Transaction Recipient

**Dune Columns:** `TX_TO` (uppercase hex), `TX_TO_HEX` (lowercase hex)

**Benefit:**
- ✅ Transaction recipient address already in logs table
- ✅ No need to join to transactions table in Silver to get `tx_to_address`
- ✅ Eliminates join overhead

**Usage:**
```sql
-- RAW layer
lower(TX_TO_HEX)::varchar(16777216) as tx_to_address

-- Bronze layer
-- Just carry forward from RAW

-- Silver layer
-- Just carry forward from Bronze (no join needed!)
```

---

## Gas Price Format: Dune vs Flipside

### Key Difference

**Flipside (Ethereum):**
- Provides gas prices in **Gwei** (1e9)
- Bronze layer converts: `gas_price * 1e9` (Gwei → Wei)
- Example: `25 Gwei * 1e9 = 25000000000 Wei`

**Dune (All Chains):**
- Provides gas prices in **Wei** (1e18) directly
- Bronze layer: **NO CONVERSION** - use directly
- Example: `25000000000` (already in Wei)

### Implementation

**Bronze Layer (Dune):**
```sql
-- Dune provides in Wei - keep in Wei (no conversion)
rt.GAS_PRICE::number(38,0) as gas_price,  -- Already in Wei
rt.MAX_FEE_PER_GAS::number(38,0) as max_fee_per_gas,  -- Already in Wei
coalesce(rt.MAX_FEE_PER_GAS, rt.GAS_PRICE)::number(38,0) as effective_gas_price,  -- Already in Wei

-- Only conversion: tx_fee (Wei to native token)
(gas_used * effective_gas_price / 1e18)::float as tx_fee,  -- Convert Wei to native token (KLAY)
```

**Bronze Layer (Ethereum/Flipside):**
```sql
-- Flipside provides in Gwei - convert to Wei
gas_price * 1e9 as gas_price,  -- Convert Gwei to Wei
max_fee_per_gas * 1e9 as max_fee_per_gas,  -- Convert Gwei to Wei
effective_gas_price * 1e9 as effective_gas_price,  -- Convert Gwei to Wei

-- Then compute tx_fee (Wei to native token)
(gas_used * effective_gas_price / 1e18)::float as tx_fee,  -- Convert Wei to native token (ETH)
```

---

## Implementation Impact

### RAW Layer

**RAW: Select AS-IS (no transformations):**
```sql
-- RAW: Just select columns AS-IS from Dune source
select
    BLOCK_DATE,  -- ✅ Dune provides this AS-IS
    TX_FROM_HEX,  -- ✅ Dune provides this AS-IS
    TX_TO_HEX,  -- ✅ Dune provides this AS-IS
    -- ... all other columns from source
from {{ source("<CHAIN>_DUNE", "logs") }}
```

**Note:** RAW layer does NOT apply transformations. All transformations happen in Bronze.

### Bronze Layer

**Bronze: Map and transform (schema alignment):**
```sql
-- Map Dune columns to standardized schema with transformations
BLOCK_DATE::date as block_date,  -- ✅ Use Dune's BLOCK_DATE (map in Bronze)
lower(TX_FROM_HEX)::varchar(16777216) as tx_from_address,  -- ✅ Map in Bronze with normalization
lower(TX_TO_HEX)::varchar(16777216) as tx_to_address,  -- ✅ Map in Bronze with normalization

-- Hash can include tx addresses from the start (they're in Bronze)
md5(concat_ws('|',
    coalesce(lower(e.contract_address), ''),
    coalesce(lower(e.origin_from_address), ''),
    coalesce(lower(e.origin_to_address), ''),
    coalesce(lower(e.tx_from_address), ''),  -- ✅ Include in Bronze hash
    coalesce(lower(e.tx_to_address), ''),  -- ✅ Include in Bronze hash
    coalesce(e.topic_0, ''),
    -- ... rest of hash fields
)) as source_row_hash
```

### Silver Layer

**Dramatically Simplified:**
```sql
-- NO JOIN NEEDED! tx addresses already in Bronze
select
    -- ... all Bronze columns ...
    e.tx_to_address,  -- ✅ Already in Bronze (from Dune)
    e.tx_from_address,  -- ✅ Already in Bronze (from Dune)
    e.source_row_hash,  -- ✅ Already includes tx addresses (from Bronze)
    -- NO hash recomputation needed!
from bronze_<chain>_events e
-- NO JOIN to transactions!
```

**Comparison with Ethereum (Flipside):**
```sql
-- Ethereum Silver (requires join)
select
    -- ... columns ...
    lower(t.to_address) as tx_to_address,  -- From join
    lower(t.from_address) as tx_from_address,  -- From join
    md5(concat_ws('|',
        e.source_row_hash,  -- Existing hash
        coalesce(lower(t.to_address), ''),  -- New enrichment
        coalesce(lower(t.from_address), '')  -- New enrichment
    )) as source_row_hash  -- Recomputed
from bronze_ethereum_events e
inner join silver_ethereum_transactions t  -- JOIN REQUIRED
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

---

## Performance Benefits

1. **No Join in Silver:** Eliminates join overhead for events model
2. **Simpler Hash:** Bronze hash already includes tx addresses, no recomputation needed
3. **Faster Processing:** Fewer operations in Silver layer
4. **Less Complexity:** Simpler code, easier to maintain

---

## Schema Alignment

**Important:** Even though Dune provides these fields directly, the Silver schema must still match Ethereum's Silver schema exactly. The difference is:

- **Ethereum:** Enriches in Silver (joins to transactions)
- **Dune Chains:** Carries forward from Bronze (already in RAW)

**Result:** Same schema, simpler implementation!

---

## Validation

**Verify in RAW layer:**
```sql
-- Check that Dune provides these columns
SELECT 
    BLOCK_DATE,
    TX_FROM_HEX,
    TX_TO_HEX
FROM zksync_dune.<chain>.logs
LIMIT 1;
```

**Verify in Bronze:**
```sql
-- Check that columns are carried forward
SELECT 
    block_date,
    tx_from_address,
    tx_to_address
FROM BRONZE.<CHAIN>.bronze_<chain>_events
LIMIT 1;
```

**Verify in Silver:**
```sql
-- Check that columns match Ethereum schema
SELECT 
    tx_from_address,
    tx_to_address
FROM SILVER.<CHAIN>.silver_<chain>_events
LIMIT 1;
```

---

## Notes

1. **Hash Strategy:** Since tx addresses are in Bronze, the Bronze hash should include them. Silver can just carry forward the Bronze hash (no recomputation needed).

2. **Schema Consistency:** The final Silver schema must still match Ethereum exactly - same columns, same order, same types. The simplification is in how we get there, not in the final result.

3. **Other Dune Chains:** This pattern may apply to other Dune-sourced chains. Check their logs table structure for similar simplifications.

---

**Last Updated:** 2025-01-XX  
**Status:** Ready for implementation

