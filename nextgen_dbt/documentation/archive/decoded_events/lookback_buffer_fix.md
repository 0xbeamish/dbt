# Lookback Buffer Fix: `lookback_days + 1` Alignment

## Issue Discovered

The `incremental_predicates` and `downstream_hashes` had mismatched lookback windows:

**Predicate (in config):**
```sql
"dbt_internal_dest.block_date >= dateadd(day, -{{ var('lookback_days', 3) + 1 }}, sysdate())"
```
→ Scans **4 days** when `lookback_days=3`

**downstream_hashes (in CTE) - BEFORE FIX:**
```sql
where block_date >= dateadd(day, -{{ lookback_days }}, sysdate())
```
→ Loaded **3 days** when `lookback_days=3`

## The Problem

This mismatch created a 1-day gap where:
- ✅ MERGE would scan day 4 rows in target table
- ❌ No hashes loaded for day 4 in `downstream_hashes`
- ⚠️ **Result**: Day 4 rows had no comparison baseline → appeared "changed" → unnecessary UDF calls

### Example Scenario

With `lookback_days=3`:
- **Day 1-3**: Hash comparison works correctly (hashes cached)
- **Day 4**: Hash comparison fails (no cached hashes)
  - All day 4 rows trigger hash mismatch
  - UDF runs on unchanged rows
  - Wasted compute and time

## Root Cause

The `+1` buffer exists for good reasons:
1. **Clock skew**: Data arriving slightly late
2. **Timezone boundaries**: Block timestamps vs system clock
3. **Safety margin**: Better to scan slightly more than miss updates

However, the hash cache wasn't respecting this buffer, creating inefficiency.

## The Fix

Updated `downstream_hashes` to match the predicate buffer:

```sql
where
    -- Standard incremental: Last N+1 days (matches incremental_predicates buffer)
    -- The +1 provides a safety margin for clock skew, timezone boundaries, and late-arriving data
    block_date >= dateadd(day, -{{ lookback_days + 1 }}, sysdate())
    {% if force_full_chains|length > 0 %}
    OR artemis_chain_id IN (forced_chains)
    {% endif %}
    {% if force_full_events|length > 0 %}
    OR topic_0 IN (forced_events)
    {% endif %}
```

## Impact

### Before Fix
```
lookback_days=3
┌─────────┬──────────┬─────────────────┬──────────┐
│   Day   │ Predicate│ Hash Cache      │  Result  │
├─────────┼──────────┼─────────────────┼──────────┤
│ Day 1   │    ✓     │       ✓         │   Good   │
│ Day 2   │    ✓     │       ✓         │   Good   │
│ Day 3   │    ✓     │       ✓         │   Good   │
│ Day 4   │    ✓     │       ✗         │   BAD!   │
└─────────┴──────────┴─────────────────┴──────────┘
```
Day 4: False positives → Unnecessary UDF calls

### After Fix
```
lookback_days=3
┌─────────┬──────────┬─────────────────┬──────────┐
│   Day   │ Predicate│ Hash Cache      │  Result  │
├─────────┼──────────┼─────────────────┼──────────┤
│ Day 1   │    ✓     │       ✓         │   Good   │
│ Day 2   │    ✓     │       ✓         │   Good   │
│ Day 3   │    ✓     │       ✓         │   Good   │
│ Day 4   │    ✓     │       ✓         │   Good   │
└─────────┴──────────┴─────────────────┴──────────┘
```
All days: Accurate hash comparison → Only truly changed rows processed

## Key Principle

**The predicate filter must always match the hash cache filter.**

Both use the same logic now:
- Standard incremental: `lookback_days + 1`
- Forced chains: Load ALL history for forced chains
- Forced events: Load ALL history for forced events

This ensures:
1. ✅ Hash comparison has complete baseline
2. ✅ No false positives from missing hashes
3. ✅ Efficient UDF usage (only changed rows)
4. ✅ Consistent behavior across all processing modes

## Testing

Verified compilation:
```bash
dbt compile --select fact_evm_decoded_events
```

✅ Compiles successfully
✅ Both predicate and hash cache now use `lookback_days + 1`
✅ Logic synchronized for normal, forced chain, and forced event modes
