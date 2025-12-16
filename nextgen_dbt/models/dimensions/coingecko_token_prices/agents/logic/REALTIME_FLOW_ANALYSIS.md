# Realtime Flow Analysis: Date Filtering & Naming Issues

## Current Issues

### 1. Date Filtering Logic in `bronze_coingecko_token_realtime.sql`

**Current Logic:**
```sql
where
    extraction_date > dateadd('day', -1, sysdate())  -- Last 24 hours
    and extraction_date = (select max_date from max_extraction)  -- Latest extraction
```

**What This Does:**
- Filters to extractions from the last 24 hours
- Takes only the **latest** extraction within that window
- Sets `date = extraction_date::date` (the date of extraction)

**Problem:**
- If extraction happens **today**, bronze has `date = today`
- If extraction happens **yesterday**, bronze has `date = yesterday`
- The bronze model only stores **one row per coingecko_id** (after deduplication)
- The `date` column represents when the extraction happened, not when the price is valid

### 2. How Gold Model Uses Bronze Data

**In `dim_token_prices_by_id.sql` (lines 30-46):**
```sql
realtime_prices as (
    -- Yesterday's realtime price
    select 
        dateadd('day', -1, to_date(sysdate())) as date,  -- Forces date = yesterday
        coingecko_id,
        token_current_price as price
    from {{ ref("bronze_coingecko_token_realtime") }}
    
    union all
    
    -- Today's realtime price
    select 
        to_date(sysdate()) as date,  -- Forces date = today
        coingecko_id,
        token_current_price as price
    from {{ ref("bronze_coingecko_token_realtime") }}
)
```

**Problem:**
- Gold model queries the same bronze table **twice** with different date assignments
- It assumes the bronze data can be used for both yesterday AND today
- But bronze only has **one row per token** with `date = extraction_date`
- If extraction was today, bronze has `date = today`, so:
  - "Yesterday's price" query: Gets today's extraction, assigns it to yesterday ❌
  - "Today's price" query: Gets today's extraction, assigns it to today ✅
- This creates incorrect data for yesterday!

### 3. Naming Convention Issue

**"Realtime" is misleading:**
- The data is not truly "real-time" (it's from CoinGecko API extractions)
- It represents the **latest available** prices, not necessarily current moment prices
- The extraction could be from today OR yesterday
- Better name: `bronze_coingecko_token_latest` or `bronze_coingecko_token_current`

### 4. Missing Silver Layer

**Current Flow:**
- Historical: `bronze_*` → `silver_coingecko_token` → `silver_coingecko_token_date_adjusted` → `gold`
- Realtime: `bronze_coingecko_token_realtime` → `gold` (skips silver!)

**Why This Is Problematic:**
- Inconsistent architecture (some data goes through silver, some doesn't)
- Silver layer is supposed to handle date adjustment logic
- Realtime data might benefit from the same date adjustment logic
- No standardization before gold layer

## Proposed Solutions

### Option 1: Fix Bronze Date Logic (Recommended)

**Change bronze to store both yesterday and today:**
```sql
-- In bronze_coingecko_token_realtime.sql
select 
    dateadd('day', -1, extraction_date::date) as date,  -- Yesterday
    coingecko_id,
    token_current_price as price,
    ...
from filtered_data
union all
select 
    extraction_date::date as date,  -- Today
    coingecko_id,
    token_current_price as price,
    ...
from filtered_data
```

**Pros:**
- Bronze stores both dates explicitly
- Gold can simply select from bronze without date manipulation
- Clearer data model

**Cons:**
- Duplicates data in bronze (same price for yesterday and today)
- But this matches the business logic (yesterday's "current" price is used for yesterday)

### Option 2: Add Silver Layer for Realtime

**Create `silver_coingecko_token_realtime`:**
- Takes bronze realtime data
- Applies date logic (yesterday + today)
- Standardizes schema
- Then gold uses silver instead of bronze

**Pros:**
- Consistent architecture (all data goes through silver)
- Centralizes date logic
- Better separation of concerns

**Cons:**
- Adds another layer (might be unnecessary if bronze can handle it)

### Option 3: Fix Gold Logic

**Change gold to use bronze date correctly:**
```sql
realtime_prices as (
    select 
        date,  -- Use bronze's date (extraction_date)
        coingecko_id,
        token_current_price as price
    from {{ ref("bronze_coingecko_token_realtime") }}
    where date >= dateadd('day', -1, to_date(sysdate()))  -- Yesterday or today
)
```

**But this still has issues:**
- If extraction was today, we miss yesterday's price
- If extraction was yesterday, we miss today's price
- We need both dates!

## Recommendation

**Best Approach: Option 1 + Rename**

1. **Fix bronze date logic** to store both yesterday and today explicitly
2. **Rename** `realtime` → `latest` or `current` for clarity
3. **Consider adding silver layer** for consistency, but it's not strictly necessary if bronze handles dates correctly

This ensures:
- Bronze has explicit date values (yesterday + today)
- Gold can simply union bronze with historical
- Clear data lineage
- Consistent with business logic (yesterday's "current" price is valid for yesterday)

