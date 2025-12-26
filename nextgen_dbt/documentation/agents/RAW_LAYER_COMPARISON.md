# RAW Layer Comparison: Flipside vs Dune

## Overview

This document compares the RAW layer implementations for Flipside-provided chains (e.g., Ethereum) and Dune-provided chains (e.g., Kaia) to ensure alignment on approach, config, and incrementals.

**Example:** Uses Ethereum (Flipside) and Kaia (Dune) as examples, but patterns apply to all chains from each provider.

---

## ✅ Config Alignment

### Common Config Settings

Both implementations use identical config patterns:

| Setting | Flipside (Ethereum) | Dune (Kaia) | Status |
|---------|---------------------|-------------|--------|
| `alias` | `fact_blocks`, `fact_events`, `fact_transactions`, `fact_traces` | `fact_blocks`, `fact_events`, `fact_transactions`, `fact_traces` | ✅ **ALIGNED** |
| `materialized` | `incremental` | `incremental` | ✅ **ALIGNED** |
| `incremental_strategy` | `merge` | `merge` | ✅ **ALIGNED** |
| `snowflake_warehouse` | `NEXT_GEN_XL` | `NEXT_GEN_XL` | ✅ **ALIGNED** |
| `database` | `RAW` | `RAW` | ✅ **ALIGNED** |
| `schema` | `<CHAIN>` (e.g., `ETHEREUM`) | `<CHAIN>` (e.g., `KAIA`) | ✅ **ALIGNED** (chain-specific) |

### Unique Key Differences

**Flipside (Ethereum):**
- Uses **standardized column names** (already transformed by Flipside)
- `unique_key`: `["block_number"]`, `["tx_hash", "event_index"]`, `["tx_hash"]`, `["tx_hash", "trace_index"]`

**Dune (Kaia):**
- Uses **Dune column names AS-IS** (per RAW layer rules)
- `unique_key`: `["NUMBER"]`, `["TX_HASH_HEX", "INDEX"]`, `["HASH_HEX"]`, `["TX_HASH_HEX", "TRACE_ADDRESS"]`

**Status:** ✅ **ALIGNED** (intentional difference - Dune chains use Dune column names, Flipside chains use standardized names)

---

## ✅ Incremental Filter Alignment

### Implementation

**Ethereum:**
```sql
where {{ date_based_incremental_filter(
    date_column='block_timestamp',
    lookback_days=5
) }}
```

**Kaia:**
```sql
where {{ date_based_incremental_filter(
    date_column='BLOCK_TIME',
    lookback_days=5
) }}
```

### Macro Usage

Both correctly use `date_based_incremental_filter` for all layers:
- `date_based_incremental_filter`: Works with both DATE and TIMESTAMP columns (used in all layers)
- Accepts `date_column` parameter which can be a DATE or TIMESTAMP column

**Status:** ✅ **ALIGNED** (both use unified macro for all layers)

---

## ✅ Test Mode Filter Alignment

Both implementations use `test_mode_filter` identically:

```sql
and {{ test_mode_filter() }}
```

**Status:** ✅ **ALIGNED**

---

## ✅ Querying Pattern Alignment

### Column Selection

**Ethereum (Flipside):**
- Selects all columns AS-IS from Flipside source
- Columns already in standardized format (lowercase, standardized names)
- Explicit type casting for schema enforcement

**Kaia (Dune):**
- Selects all columns AS-IS from Dune source
- Columns in Dune format (uppercase, Dune naming)
- Explicit type casting for schema enforcement

**Status:** ✅ **ALIGNED** (both follow RAW layer rules: AS-IS selection with type casting)

### Type Casting

Both use explicit type casting:
- `::number(38,0)` for numeric columns
- `::varchar(16777216)` for string columns
- `::timestamp_ntz(9)` for timestamps
- `::date` for dates
- `::boolean` for booleans
- `::variant` for JSON/variant columns

**Status:** ✅ **ALIGNED**

### Column Ordering

**Ethereum:**
- Matches Flipside source column order exactly
- Comment: "Column order matches Flipside fact_blocks CSV exactly"

**Kaia:**
- Matches Dune source column order exactly
- Comment: "Column order matches Dune blocks table"

**Status:** ✅ **ALIGNED**

---

## ✅ Comments and Documentation

Both implementations include:
- Header comments explaining RAW layer purpose
- Notes about explicit column listing to prevent schema drift
- Test mode usage instructions
- Column order matching source

**Status:** ✅ **ALIGNED**

---

## Summary

### ✅ Aligned Areas

1. **Config settings**: Identical patterns (materialized, strategy, warehouse, database)
2. **Test mode filtering**: Both use `test_mode_filter()` identically
3. **Querying patterns**: Both select AS-IS with explicit type casting
4. **Column ordering**: Both match source order exactly
5. **Documentation**: Both have comprehensive comments

### ✅ Issues Fixed

1. **Incremental filter macro**: ✅ **CONSOLIDATED** - Both now use unified `date_based_incremental_filter` for all layers
   - **Status**: Consolidated `timestamp_based_incremental_filter` into `date_based_incremental_filter` (works with both DATE and TIMESTAMP)

### ✅ Intentional Differences

1. **Unique keys**: Kaia uses Dune column names (e.g., `NUMBER`, `TX_HASH_HEX`), Ethereum uses standardized names (e.g., `block_number`, `tx_hash`)
   - **Reason**: RAW layer selects AS-IS, so unique keys match source column names
   - **Status**: ✅ **CORRECT** (per RAW layer rules)

2. **Schema names**: `ETHEREUM` vs `KAIA` (chain-specific)
   - **Status**: ✅ **CORRECT** (per architecture)

---

## Recommendations

### ✅ All Issues Resolved

1. **Incremental filter macro**: ✅ **CONSOLIDATED** - All models now use unified `date_based_incremental_filter`
   - Ethereum: Updated all RAW and Bronze models
   - Kaia: Updated all RAW and Bronze models
   - Removed redundant `timestamp_based_incremental_filter` macro

### No Other Changes Needed

All other aspects are properly aligned:
- Config patterns match
- Test mode filtering matches
- Querying patterns match
- Documentation matches

---

## Conclusion

**Overall Status:** ✅ **FULLY ALIGNED**

The implementations are fully aligned on approach, config, and incrementals. All issues have been resolved:

1. ✅ Config patterns match
2. ✅ Incremental filtering uses unified macro (`date_based_incremental_filter` - works with both DATE and TIMESTAMP)
3. ✅ Test mode filtering matches
4. ✅ Querying patterns match (AS-IS selection with type casting)
5. ✅ Documentation matches

**Next Steps:**
- ✅ All alignment issues resolved
- Continue maintaining alignment as new chains are added

