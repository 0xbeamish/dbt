# Legacy vs NextGen Realtime Flow Comparison

## Legacy Implementation Analysis

### 1. Legacy `fact_coingecko_token_realtime_data.sql`

**Date Filtering:**
```sql
where
    extraction_date > DATEADD('day', -1, SYSDATE()) AND
    extraction_date = (SELECT MAX(extraction_date) AS max_date FROM ...)
```

**Date Assignment:**
```sql
select
    extraction_date::date as date,  -- One date per token
    token_id,
    token_current_price,
    ...
```

**Result:**
- ✅ Same filtering logic as nextgen (last 24 hours, latest extraction)
- ✅ Same issue: Only stores **one date** per token (`date = extraction_date`)
- ❌ If extraction is today, bronze has `date = today` only
- ❌ If extraction is yesterday, bronze has `date = yesterday` only

### 2. Legacy `get_coingecko_price_with_latest()` Macro

**Implementation:**
```sql
-- Historical prices (up to yesterday)
select date as date, shifted_token_price_usd as price
from fact_coingecko_token_date_adjusted_gold
where coingecko_id = 'ethereum'
    and date < dateadd(day, -1, to_date(sysdate()))

union

-- Yesterday's realtime price
select dateadd('day', -1, to_date(sysdate())) as date, token_current_price as price
from fact_coingecko_token_realtime_data
where token_id = 'ethereum'
```

**Key Observations:**
- ✅ Gets historical prices from `fact_coingecko_token_date_adjusted_gold` (up to yesterday)
- ✅ Gets **only yesterday's price** from realtime table
- ❌ **Does NOT get today's price!** Only returns up to yesterday
- ❌ Queries `fact_coingecko_token_realtime_data` which has `date = extraction_date`, but assigns `date = yesterday` in SELECT
- ❌ **Same issue as nextgen**: If extraction was today, it incorrectly assigns today's price to yesterday

### 3. Legacy `get_coingecko_price_with_current_day()` Macro

**Implementation:**
```sql
-- Historical prices (up to yesterday)
select date as date, shifted_token_price_usd as price
from fact_coingecko_token_date_adjusted_gold
where coingecko_id = 'ethereum'
    and date < dateadd(day, -1, to_date(sysdate()))

union

-- Yesterday's realtime price
select dateadd('day', -1, to_date(sysdate())) as date, token_current_price as price
from fact_coingecko_token_realtime_data
where token_id = 'ethereum'

union

-- Today's realtime price
select to_date(sysdate()) as date, token_current_price as price
from fact_coingecko_token_realtime_data
where token_id = 'ethereum'
```

**Key Observations:**
- ✅ Gets historical prices (up to yesterday)
- ✅ Gets **both yesterday AND today** from realtime table
- ❌ **Queries the same table twice** with different date assignments
- ❌ **Same issue as nextgen**: If `fact_coingecko_token_realtime_data` has `date = today`, then:
  - "Yesterday's price" query: Gets today's extraction, assigns it to yesterday ❌
  - "Today's price" query: Gets today's extraction, assigns it to today ✅
- ❌ This creates **incorrect data for yesterday**!

### 4. Legacy `get_multiple_coingecko_price_with_latest()` Macro

**Implementation:**
```sql
-- Historical prices (up to yesterday)
select date, price, coingecko_id
from fact_coingecko_token_date_adjusted_gold
where date < dateadd(day, -1, to_date(sysdate()))

union

-- Yesterday's realtime price
select dateadd('day', -1, to_date(sysdate())) as date, token_current_price as price, token_id as coingecko_id
from fact_coingecko_token_realtime_data

union

-- Today's realtime price
select to_date(sysdate()) as date, token_current_price as price, token_id as coingecko_id
from fact_coingecko_token_realtime_data
```

**Same pattern**: Queries realtime table twice with different date assignments.

## Comparison: Legacy vs NextGen

| Aspect | Legacy | NextGen | Issue |
|--------|--------|---------|-------|
| **Bronze date filtering** | ✅ Same: `extraction_date > DATEADD('day', -1, SYSDATE())` | ✅ Same | Both filter to last 24 hours |
| **Bronze date storage** | ❌ `date = extraction_date` (one date) | ❌ Same | Both only store one date per token |
| **Macro/Table logic** | ❌ Queries realtime table twice, assigns different dates | ❌ Same pattern in gold models | Both have the same bug! |
| **Yesterday + Today** | ✅ `get_coingecko_price_with_current_day()` gets both | ✅ Gold models get both | Both try to get both dates |
| **Data correctness** | ❌ Incorrect if extraction is today | ❌ Same issue | Both have the same bug |

## The Core Problem (Both Legacy and NextGen)

**The Issue:**
1. Bronze/realtime table stores `date = extraction_date` (one row per token)
2. Gold/macro queries the same table twice:
   - Once for yesterday: `dateadd('day', -1, to_date(sysdate())) as date`
   - Once for today: `to_date(sysdate()) as date`
3. **If extraction was today:**
   - Bronze has `date = today`
   - "Yesterday" query: Gets today's data, assigns to yesterday ❌
   - "Today" query: Gets today's data, assigns to today ✅
4. **Result**: Yesterday gets today's price (incorrect!)

**If extraction was yesterday:**
- Bronze has `date = yesterday`
- "Yesterday" query: Gets yesterday's data, assigns to yesterday ✅
- "Today" query: Gets yesterday's data, assigns to today ❌
- **Result**: Today gets yesterday's price (stale but acceptable for "current" price)

## Conclusion

**✅ Confirmed: Legacy has the SAME behavior and issues!**

Both legacy and nextgen:
1. Filter to latest extraction from last 24 hours
2. Store only one date per token (`date = extraction_date`)
3. Query the same table twice with different date assignments
4. Have the same bug: If extraction is today, yesterday gets today's price

**The naming "realtime" is misleading in both:**
- It's not truly "real-time"
- It's the "latest available" price from CoinGecko API
- The extraction could be from today or yesterday

**Recommendation:**
- Fix bronze to store both dates explicitly (yesterday + today)
- This matches the business logic: yesterday's "current" price is valid for yesterday
- Rename "realtime" → "latest" or "current" for clarity

