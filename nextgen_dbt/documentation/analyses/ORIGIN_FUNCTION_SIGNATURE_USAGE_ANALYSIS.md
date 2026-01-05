# Origin Function Signature Usage Analysis

**Date**: 2025-12-30 (Updated)
**Purpose**: Document the current state and rationale for `origin_function_signature` field in nextgen_dbt, including transaction address field naming standardization.

---

## Executive Summary

`origin_function_signature` represents the function signature (first 4 bytes: `0x` + 8 hex characters) of the **top-level transaction** that initiated a trace/event. Current implementation:

- **Events**: Set to NULL for all chains (Dune, Goldsky) - NOT used in Core layer
- **Traces**: Set to NULL for Kaia (Dune), has data for Ethereum (Flipside provides)
- **Transaction Addresses**: Standardized to `tx_from_address`/`tx_to_address` (removed legacy `origin_from_address`/`origin_to_address`)
- **Provider-dependent**: Only Flipside provides origin_function_signature; Dune/Goldsky do not

**Decision**: **Removed joins** for origin_function_signature. Field kept for schema alignment but set to NULL where not provided. Focus shifted to standardizing transaction address naming.

---

## What is `origin_function_signature`?

### Definition

The function signature of the **top-level transaction** that initiated the execution. This is extracted from the first 4 bytes of the transaction's input data:

```sql
case
    when length(input_data) >= 10 then substring(input_data, 1, 10)
    else null
end as origin_function_signature
```

### Key Characteristics

- **Transaction-specific**: Each transaction has its own function signature (not chain-specific)
- **Immutable**: Once a transaction is confirmed, this value never changes
- **Same for all traces in a transaction**: All traces from the same transaction share the same `origin_function_signature`
- **Different from trace `input`**: The trace's `input` field contains the function call data for that specific trace, not the original transaction

### Example

For a transaction calling `transfer(address,uint256)`:
- **Transaction input**: `0xa9059cbb000000000000000000000000...` (function signature + parameters)
- **origin_function_signature**: `0xa9059cbb` (first 4 bytes)
- **Trace input**: `0xa9059cbb000000000000000000000000...` (same for the top-level trace, but different for nested traces)

---

## Provider Differences

### Ethereum (Flipside)

✅ **Provided directly** in RAW layer
- **Events**: Has `origin_function_signature` in RAW
- **Traces**: Has `origin_function_signature` in RAW
- **Transaction Addresses**: Provides `origin_from_address`/`origin_to_address` → Renamed to `tx_from_address`/`tx_to_address` in Bronze
- No join required for any fields

### Kaia (Dune)

❌ **NOT provided** in RAW layer
- **Events**: `origin_function_signature` set to NULL, `tx_succeeded` set to NULL
- **Traces**: `origin_function_signature` set to NULL
- **Transaction Addresses**: Provides `TX_FROM_HEX`/`TX_TO_HEX` directly in logs/traces → Renamed to `tx_from_address`/`tx_to_address` in Bronze
- **No join needed** (transaction addresses available in RAW)

### Abstract (Goldsky)

❌ **NOT provided** in RAW layer
- **Events**: `origin_function_signature` set to NULL, `tx_succeeded` set to NULL
- **Traces**: N/A (Goldsky does not provide traces data)
- **Transaction Addresses**: NOT in logs → **Join required in Silver** to enrich with `tx_from_address`/`tx_to_address`

---

## Legacy Usage Analysis

### Direct Usage in `fact_traces`

**1 usage found**:

#### `models/staging/four_meme/fact_four_meme_tokens_migrated.sql`
```sql
SELECT 
    block_timestamp::date as date,
    COUNT(DISTINCT tx_hash) as tokens_graduated
FROM {{ source("BSC_FLIPSIDE", "fact_traces") }}
WHERE (
    ORIGIN_FUNCTION_SIGNATURE ILIKE '0xa34aa3d2%' OR
    ORIGIN_FUNCTION_SIGNATURE ILIKE '0xe3412e3d%' OR
    ORIGIN_FUNCTION_SIGNATURE ILIKE '0x55110640%'
)   
AND lower(ORIGIN_TO_ADDRESS) IN (...)
GROUP BY 1
```

**Purpose**: Filter traces by the function signature of the top-level transaction to identify specific token migration functions.

### Usage in `ez_token_transfers` (Downstream)

**2 usages found**:

#### `models/staging/rocketpool/fact_rocketpool_expenses.sql`
```sql
SELECT
    date(block_timestamp) as date,
    sum(amount) as token_incentives_native,
    sum(amount_usd) as token_incentives_usd
FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
WHERE
    contract_address = lower('0xd33526068d116ce69f19a9ee46f0bd304f21a51f')
    AND from_address in (...)
    AND origin_function_signature = '0x5d3e8ffa' -- submitRewardSnapshot function
GROUP BY 1
```

**Purpose**: Filter token transfers by the function signature to identify transfers that occurred via the `submitRewardSnapshot` function.

#### `models/staging/synthetix/fact_synthetix_service_cashflow_by_token_and_chain.sql`
```sql
-- Ethereum
from {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
where lower(origin_function_signature) in (lower('0x458efde3'), lower('0x34c7fec9'))
    and lower(symbol) = lower('SNX')

-- Optimism  
from {{ source('OPTIMISM_FLIPSIDE', 'ez_token_transfers') }}
where lower(origin_function_signature) in (lower('0x34c7fec9'))
    and lower(symbol) = lower('SNX')
```

**Purpose**: Filter token transfers by function signature to identify Synthetix service cashflow transactions (specific function calls).

### Usage Pattern

All usage is for **filtering/identifying specific function calls**:
- Identifying token migrations (`four_meme`)
- Identifying reward submissions (`rocketpool`)
- Identifying service cashflow transactions (`synthetix`)

**Note**: These use cases filter by the **top-level transaction's function**, not the individual trace's function (which would use the `input` field).

---

## Is it Sourcable from `gold_chains_metadata.chains`?

**No** ❌

### Why Not?

`origin_function_signature` is **transaction-specific**, not chain-specific:
- Each transaction has its own function signature
- Different transactions on the same chain have different function signatures
- It varies by transaction, not by chain

`gold_chains_metadata.chains` contains **chain-level metadata**:
- Chain identity (name, ID, type)
- Token information (native token, gas token)
- L2 metadata (settlement chain, tech stack)
- Display information (block explorer, display name)

**Conclusion**: `origin_function_signature` must be sourced from the transaction data itself, not from chain metadata.

---

## Current Implementation (Nextgen)

### Ethereum (Flipside) - Bronze Events & Traces

```sql
-- No join needed - provided directly in RAW layer
select
    ...
    lower(r.origin_from_address) as tx_from_address,  -- Renamed from origin_from_address
    lower(r.origin_to_address) as tx_to_address,  -- Renamed from origin_to_address
    r.origin_function_signature,  -- Flipside provides (has data)
    r.tx_succeeded,  -- Flipside provides (has data) - NOTE: Not used in Core for events
    ...
from raw_traces r
cross join chain_assignment c
```

**Key Points**:
- ✅ Transaction addresses renamed to `tx_*` convention
- ✅ `origin_function_signature` has data (Flipside provides)
- ✅ `tx_succeeded` has data but NOT used in Core for events

### Kaia (Dune) - Bronze Events & Traces

```sql
-- No join needed - transaction addresses provided in RAW
select
    ...
    lower(rt.TX_FROM_HEX)::varchar(16777216) as tx_from_address,  -- From Dune logs/traces
    lower(rt.TX_TO_HEX)::varchar(16777216) as tx_to_address,  -- From Dune logs/traces
    null::varchar(16777216) as origin_function_signature,  -- Dune doesn't provide (not used in Core)
    null::boolean as tx_succeeded,  -- Dune doesn't provide (not used in Core for events)
    ...
from raw_traces rt
cross join chain_assignment c
```

**Key Points**:
- ✅ Transaction addresses provided directly by Dune (no join needed)
- ✅ `origin_function_signature` set to NULL (Dune doesn't provide, not used in Core)
- ✅ `tx_succeeded` set to NULL for events (not used in Core)

### Abstract (Goldsky) - Bronze Events (No Traces)

```sql
-- Bronze: No join - transaction addresses NOT available in RAW
select
    ...
    null::varchar(16777216) as origin_function_signature,  -- Goldsky doesn't provide (schema alignment)
    null::boolean as tx_succeeded,  -- Goldsky doesn't provide (schema alignment)
    ...
from raw_events re
cross join chain_assignment c
```

**Silver: Join to transactions for enrichment**

```sql
-- Silver: Join required - Goldsky doesn't provide tx addresses in logs
select
    e.*,
    null::varchar(16777216) as origin_function_signature,  -- Schema alignment
    null::boolean as tx_succeeded,  -- Schema alignment
    lower(t.from_address) as tx_from_address,  -- From Silver join
    lower(t.to_address) as tx_to_address,  -- From Silver join
    md5(concat_ws('|',
        e.source_row_hash,
        coalesce(lower(t.from_address), ''),
        coalesce(lower(t.to_address), '')
    )) as source_row_hash  -- Recomputed with enrichment
from bronze_events e
inner join {{ ref("silver_abstract_transactions") }} t
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

**Key Points**:
- ✅ No join in Bronze (Goldsky doesn't provide tx addresses)
- ✅ Join in Silver only (provider-specific pattern)
- ✅ `origin_function_signature` and `tx_succeeded` set to NULL (schema alignment)

---

## Do We Truly Need This Field?

### Core Layer Usage Analysis

**Finding**: `origin_function_signature` is **NOT actively used** in the Core layer:
- ✅ Used in 3 **legacy** models (pre-nextgen)
- ❌ NOT used in nextgen Core models for filtering or logic
- ❌ NOT used in Core for events (only found mentions in comments for traces)

### Decision: Set to NULL (Except Flipside)

**Rationale**:
1. **No Core Usage**: Field is not used in nextgen Core layer (fact_evm_decoded_events, fact_evm_token_transfers, etc.)
2. **Provider Inconsistency**: Only Flipside provides it; Dune/Goldsky do not
3. **Avoid Unnecessary Joins**: Removing joins improves Bronze layer performance
4. **Schema Alignment**: Field kept for UNION ALL compatibility but set to NULL where not provided
5. **Future-Proof**: Can be populated later if Core usage emerges (field is nullable)

### Implementation Decision

**Events**:
- ✅ Ethereum (Flipside): Has data (provided in RAW)
- ✅ Kaia (Dune): Set to NULL
- ✅ Abstract (Goldsky): Set to NULL

**Traces**:
- ✅ Ethereum (Flipside): Has data (provided in RAW)
- ✅ Kaia (Dune): Set to NULL

### Transaction Address Standardization

**Primary Focus**: Standardize transaction address naming across all chains

**Old Pattern** (Inconsistent):
- `origin_from_address` / `origin_to_address` (Ethereum, Kaia Bronze)
- `tx_from_address` / `tx_to_address` (Ethereum Silver, Kaia join, Abstract join)

**New Pattern** (Standardized):
- ✅ **All chains**: Use `tx_from_address` / `tx_to_address`
- ✅ **Provider-based enrichment**:
  - **Flipside**: Rename in Bronze (provided in RAW)
  - **Dune**: Rename in Bronze (provided in RAW logs/traces)
  - **Goldsky**: Join in Silver (not in RAW, must enrich)

---

## Implementation Decision Summary

### Chosen Approach: Set to NULL (Except Flipside) ✅ **IMPLEMENTED**

**Rationale**:
1. **No Core Usage**: Field not used in nextgen Core layer
2. **Performance**: Eliminates unnecessary joins in Bronze
3. **Provider-Based**: Only populate when provider gives it for free (Flipside)
4. **Schema Compatibility**: Field kept (as NULL) for UNION ALL compatibility
5. **Future-Proof**: Can populate later if use case emerges

**Implementation**:
- ✅ Ethereum (Flipside): Keep data (provided in RAW)
- ✅ Kaia (Dune): Set to NULL (no join)
- ✅ Abstract (Goldsky): Set to NULL (no join)

### Key Changes Made

#### 1. Removed Joins for origin_function_signature
- **Before**: Kaia joined to transactions in Bronze to extract `origin_function_signature`
- **After**: Kaia sets `origin_function_signature` to NULL (no join)

#### 2. Standardized Transaction Address Naming
- **Before**: Mix of `origin_from_address`/`origin_to_address` and `tx_from_address`/`tx_to_address`
- **After**: Consistently use `tx_from_address`/`tx_to_address` everywhere

#### 3. Provider-Based Transaction Address Pattern

**Flipside (Ethereum)**:
```sql
-- Bronze: Rename from origin_* to tx_*
lower(r.origin_from_address) as tx_from_address,  -- From RAW
lower(r.origin_to_address) as tx_to_address,  -- From RAW
r.origin_function_signature,  -- From RAW (has data)

-- Silver: Simple pass-through (no join)
```

**Dune (Kaia)**:
```sql
-- Bronze: Rename from TX_*_HEX to tx_*
lower(rt.TX_FROM_HEX) as tx_from_address,  -- From RAW logs/traces
lower(rt.TX_TO_HEX) as tx_to_address,  -- From RAW logs/traces
null as origin_function_signature,  -- Dune doesn't provide

-- Silver: Simple pass-through (no join)
```

**Goldsky (Abstract)**:
```sql
-- Bronze: No transaction fields
null as origin_function_signature,  -- Goldsky doesn't provide

-- Silver: Join to transactions for enrichment
lower(t.from_address) as tx_from_address,  -- From join
lower(t.to_address) as tx_to_address,  -- From join
null as origin_function_signature,  -- Schema alignment
```

### Performance Impact

**Before**:
- Kaia Bronze: Join to transactions (for origin_function_signature)
- Abstract Bronze: Join to transactions (for origin_function_signature + tx addresses)
- Ethereum Silver: Join to transactions (for tx_from/tx_to, creating duplicates)

**After**:
- ✅ Kaia Bronze: No join (tx addresses in RAW)
- ✅ Abstract Bronze: No join (enrichment moved to Silver)
- ✅ Ethereum Bronze: No join (renamed fields in Bronze)
- ✅ Ethereum Silver: No join (simple pass-through)
- ✅ Kaia Silver: No join (simple pass-through)
- ✅ Abstract Silver: Single join (only chain that needs it)

**Result**: Eliminated 3 unnecessary joins, kept 1 necessary join (Abstract Silver).

---

## Conclusion

### Final Implementation

`origin_function_signature` is **set to NULL** for all chains except Ethereum (Flipside), where it's provided for free in RAW data. The decision was driven by:

1. **No usage in Core layer** for nextgen models
2. **Provider inconsistency** (only Flipside provides it)
3. **Performance optimization** (removed unnecessary joins)
4. **Schema compatibility** maintained (field exists, just NULL)

### Transaction Address Standardization

The primary achievement was **standardizing transaction address naming** to `tx_from_address`/`tx_to_address` across all chains, with a **provider-based enrichment pattern**:

- **Flipside**: Rename in Bronze (provided in RAW)
- **Dune**: Rename in Bronze (provided in RAW)
- **Goldsky**: Join in Silver (not in RAW)

This pattern is now documented in the updated `GOLDSKY_CHAIN_MIGRATION_GUIDE.md` for future chain migrations.

### Future Considerations

If `origin_function_signature` usage emerges in Core layer:
- Can be populated by adding joins back (field is nullable, no schema changes needed)
- Would require full refresh to backfill historical data
- Should be justified by concrete Core layer use cases (not legacy models)

