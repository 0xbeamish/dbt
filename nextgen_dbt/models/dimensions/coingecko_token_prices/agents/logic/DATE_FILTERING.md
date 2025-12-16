# Date Filtering Analysis: `extraction_date > DATEADD('day', -1, SYSDATE())`

## The Question

If `extraction_date` is a **DATE** type (not TIMESTAMP), does `extraction_date > DATEADD('day', -1, SYSDATE())` actually capture anything?

## Analysis

### Scenario: `extraction_date` is DATE type

**Example:**
- Today: `2024-01-15 10:30:00` (SYSDATE() returns TIMESTAMP)
- `DATEADD('day', -1, SYSDATE())` = `2024-01-14 10:30:00` (TIMESTAMP)

**When comparing DATE to TIMESTAMP:**
- Snowflake casts DATE to TIMESTAMP at midnight (00:00:00)
- `extraction_date = 2024-01-14` (DATE) → `2024-01-14 00:00:00` (TIMESTAMP)
- `extraction_date = 2024-01-15` (DATE) → `2024-01-15 00:00:00` (TIMESTAMP)

**Comparison Results:**
- `2024-01-14 00:00:00 > 2024-01-14 10:30:00` = **FALSE** ❌ (yesterday's date does NOT match)
- `2024-01-15 00:00:00 > 2024-01-14 10:30:00` = **TRUE** ✅ (today's date DOES match)

**Conclusion:** If `extraction_date` is DATE, the filter `extraction_date > DATEADD('day', -1, SYSDATE())` would:
- ✅ Capture **today's** extractions
- ❌ **NOT capture yesterday's** extractions (even if they exist!)

### Scenario: `extraction_date` is TIMESTAMP type

**Example:**
- Today: `2024-01-15 10:30:00`
- `DATEADD('day', -1, SYSDATE())` = `2024-01-14 10:30:00`

**Comparison Results:**
- `extraction_date = 2024-01-14 08:00:00` → `2024-01-14 08:00:00 > 2024-01-14 10:30:00` = **FALSE** ❌
- `extraction_date = 2024-01-14 12:00:00` → `2024-01-14 12:00:00 > 2024-01-14 10:30:00` = **TRUE** ✅
- `extraction_date = 2024-01-15 08:00:00` → `2024-01-15 08:00:00 > 2024-01-14 10:30:00` = **TRUE** ✅

**Conclusion:** If `extraction_date` is TIMESTAMP, the filter captures:
- ✅ Extractions from yesterday **after 10:30 AM** (or whatever time SYSDATE() is)
- ✅ All extractions from today

## What the Legacy Code Actually Does

Looking at `fact_coingecko_token_realtime_data.sql`:
```sql
select extraction_date::date as date, parse_json(source_json) as data
from {{ source("PROD_LANDING", "raw_coingecko_token_realtime_data") }}
WHERE
    extraction_date > DATEADD('day', -1, SYSDATE()) AND
    extraction_date = (SELECT MAX(extraction_date) AS max_date FROM ...)
```

**Key Observation:**
- The code casts `extraction_date::date` in the SELECT, but **doesn't cast it in the WHERE clause**
- This suggests `extraction_date` in the source table is likely a **TIMESTAMP** type
- The filter `extraction_date > DATEADD('day', -1, SYSDATE())` would work correctly if it's TIMESTAMP

## The Real Issue

**If `extraction_date` is TIMESTAMP:**
- The filter `extraction_date > DATEADD('day', -1, SYSDATE())` captures:
  - Yesterday's extractions after the current time (e.g., if it's 10:30 AM, captures yesterday after 10:30 AM)
  - All of today's extractions
- Then `extraction_date = MAX(extraction_date)` takes the latest one
- **This works, but is time-of-day dependent!**

**If `extraction_date` is DATE:**
- The filter would only capture today's extractions
- Yesterday's extractions would be excluded
- **This is a bug!**

## The Actual Behavior

**If `extraction_date` is DATE:**
- `extraction_date > DATEADD('day', -1, SYSDATE())` would only capture **today's** extractions
- Yesterday's extractions would be **excluded** (even if they exist!)
- This is likely a **bug** in both legacy and nextgen

**If `extraction_date` is TIMESTAMP:**
- The filter works, but is **time-of-day dependent**
- If it's 10:30 AM today, it captures yesterday's extractions after 10:30 AM
- This is fragile and could miss data

## Recommendation

**Option 1: Use DATE comparison (if extraction_date is DATE)**
```sql
where extraction_date >= dateadd('day', -1, to_date(sysdate()))
    and extraction_date = (select max(extraction_date) from ...)
```

**Option 2: Use TIMESTAMP comparison (if extraction_date is TIMESTAMP)**
```sql
where extraction_date >= dateadd('hour', -24, sysdate())
    and extraction_date = (select max(extraction_date) from ...)
```

**Option 3: Most robust - check both today and yesterday**
```sql
where extraction_date::date >= dateadd('day', -1, to_date(sysdate()))
    and extraction_date = (select max(extraction_date) from ...)
```

This casts to DATE first, ensuring we capture both yesterday and today regardless of the source data type.

## Current Implementation Decision

**Status: Intentionally matching legacy behavior**

The current filter `extraction_date > DATEADD('day', -1, SYSDATE())` has known limitations:
- If `extraction_date` is DATE: Only captures today (misses yesterday) ⚠️
- If `extraction_date` is TIMESTAMP: Time-dependent, could miss yesterday morning ⚠️

**However, we are intentionally using this filter to match legacy exactly:**
- Legacy uses: `extraction_date > DATEADD('day', -1, SYSDATE())`
- NextGen uses: `extraction_date > dateadd('day', -1, sysdate())` (exact match)
- This ensures parity with legacy, even with its limitations
- See `TIMING_DELTA_EXPLANATION.md` for why differences in recent dates are expected

**Future Improvement:**
- If we want to improve this in the future, we could use Option 3 (most robust)
- But this would create differences from legacy, so it's deferred for now

