# Timing Delta Explanation: Why Legacy and NextGen May Differ

## The Core Issue

Both Legacy and NextGen use `MAX(extraction_date)` to select the latest extraction from the landing table:

**Legacy:**
```sql
extraction_date = (SELECT MAX(extraction_date) FROM raw_coingecko_token_realtime_data)
```

**NextGen:**
```sql
extraction_date = (SELECT MAX(extraction_date) FROM raw_coingecko_metrics_snapshots)
```

## Why This Causes Differences

With **21,000+ records** in the landing table and **continuous extractions** happening throughout the day:

1. **Legacy** (`fact_coingecko_token_realtime_data` - TABLE, rebuilt each run):
   - Captures `MAX(extraction_date)` **at the time it runs**
   - Example: If run at 2:00 PM, captures `extraction_date = '2025-12-08 14:00:00'`

2. **NextGen** (`bronze_coingecko_metric_snapshot_deduplicated` - INCREMENTAL):
   - Captures `MAX(extraction_date)` **at the time it last ran**
   - Example: If last run at 6:00 PM, captured `extraction_date = '2025-12-08 18:00:00'`

3. **Result**: Different extractions = Different prices = Validation mismatches

## UTC Timezone Issues

The user observed **2025-12-09 values** in the table, likely due to UTC timezone:
- If extraction happens at 11:00 PM PST on 2025-12-08, it's already 2025-12-09 in UTC
- This can cause date assignment issues when casting `extraction_date::date`

## When Will They Match?

**Only when:**
1. Both systems run at the **exact same time**
2. Both capture the **same MAX(extraction_date)**
3. Both use the **same extraction** for pricing

## Impact on Validation

- **Historical dates (30+ days ago)**: ✅ Should match (from date_adjusted, no timing issues)
- **Recent dates (last 2 days)**: ⚠️ May differ due to timing
  - Different extraction_date selections
  - Different prices from different extractions
  - UTC timezone date assignment issues

## Solutions

### Option 1: Accept Timing Differences (Recommended)
- Document that validation should be run at the same time for both systems
- Accept that recent dates may have small differences due to timing
- Focus validation on historical dates where timing doesn't matter

### Option 2: Use Fixed Extraction Window
- Instead of `MAX(extraction_date)`, use extraction_date from a specific time window
- Example: `extraction_date >= DATEADD('hour', -1, SYSDATE()) AND extraction_date = MAX(...)`
- More deterministic but still has timing window

### Option 3: Store Extraction Timestamp
- Store the actual `extraction_date` timestamp in downstream tables
- Use this for validation comparisons
- Allows identifying which extraction was used

## Current State

- **Code Logic**: ✅ Matches legacy exactly
- **Timing**: ⚠️ Will differ unless run at same time
- **Validation**: ⚠️ Recent dates may show differences due to timing

## Recommendation

**For validation purposes:**
1. Run both systems at the same time
2. Compare extraction_date timestamps to confirm they match
3. Accept small differences in recent dates due to timing
4. Focus validation on historical dates (30+ days ago) where timing doesn't matter

