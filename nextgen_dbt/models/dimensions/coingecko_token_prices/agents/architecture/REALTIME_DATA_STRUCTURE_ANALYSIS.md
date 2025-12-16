# Realtime Data Structure Analysis

## Data Understanding from Source

### Key Fields

1. **`extraction_date`** (TIMESTAMP: `2025-02-18 22:56:46.404`)
   - **Purpose**: Metadata - when WE scraped/extracted this data from CoinGecko API
   - **Type**: TIMESTAMP (not DATE)
   - **Meaning**: Ingestion timestamp, not data validity date

2. **`last_updated`** (TIMESTAMP: `2025-02-18 22:56:52.744`, varies per token)
   - **Purpose**: When CoinGecko last refreshed/updated this token's data
   - **Type**: TIMESTAMP
   - **Meaning**: Data freshness indicator from CoinGecko's perspective
   - **Variability**: Can differ per token (some tokens updated recently, others hours/days ago)

3. **`current_price`** and other metrics
   - **Purpose**: Point-in-time snapshot of token metrics
   - **Meaning**: The "current" state of the token at the time of extraction

## Table Nature

**This is a point-in-time snapshot table:**
- Each extraction represents a snapshot of ALL tokens' current state
- `extraction_date` = when we captured the snapshot
- `last_updated` = when CoinGecko last refreshed each token's data
- The table contains one row per token per extraction

## Implications for Date Assignment

### Current Approach (Using `extraction_date::date`)

**What we're doing:**
- Bronze sets `date = extraction_date::date` (the date we scraped)
- Gold uses this for both "yesterday" and "today" pricing

**Rationale:**
- `extraction_date::date` represents "the date we captured this snapshot"
- Consistent across all tokens (all from same extraction)
- Simple and predictable

**Limitation:**
- If we scrape at 11 PM on Feb 18, `extraction_date::date = 2025-02-18`
- But we want to use this data for both Feb 18 (today) AND Feb 17 (yesterday)
- Current approach only stores one date per token

### Alternative: Using `last_updated::date`

**What this would mean:**
- Each token could have a different date based on when CoinGecko last updated it
- More accurate to CoinGecko's actual data freshness

**Problems:**
- Inconsistent dates across tokens in same extraction
- `last_updated` can be stale (hours/days old for some tokens)
- Harder to join and reason about
- Doesn't solve the "yesterday + today" problem

### Best Approach: Store Both Dates Explicitly

**Recommendation:**
- Use `extraction_date::date` as the primary date (when we captured the snapshot)
- Store the same price for BOTH yesterday and today in bronze
- Rationale: Yesterday's "current" price snapshot is valid for yesterday

**Implementation:**
```sql
-- In bronze_coingecko_token_realtime.sql
select 
    dateadd('day', -1, extraction_date::date) as date,  -- Yesterday
    coingecko_id,
    token_current_price,
    ...
from grouped_data
union all
select 
    extraction_date::date as date,  -- Today
    coingecko_id,
    token_current_price,
    ...
from grouped_data
```

## Naming Convention

**Current name: "realtime"**
- ❌ Misleading - not truly real-time
- ❌ Suggests live/streaming data
- ❌ Doesn't convey snapshot nature

**Better alternatives:**
1. **`latest_snapshot`** ✅
   - Clear: represents latest point-in-time snapshot
   - Accurate: describes what the data is

2. **`current_metrics`** ✅
   - Clear: current metrics at time of extraction
   - Descriptive: what the data contains

3. **`snapshot`** ✅
   - Simple and clear
   - Accurate: it's a snapshot

**Recommendation: `latest_snapshot`**
- Most descriptive
- Clearly indicates it's the latest available snapshot
- Distinguishes from historical time-series data

## Data Quality Considerations

**`last_updated` field:**
- Should be exposed in bronze for data quality monitoring
- Can identify stale data (tokens not updated recently)
- Useful for filtering out tokens with very old `last_updated` values
- But should NOT be used as the primary date field (too variable)

**Example use case:**
```sql
-- Filter out tokens that haven't been updated in 7+ days
where last_updated >= dateadd('day', -7, sysdate())
```

## Summary

1. **`extraction_date`** = When we scraped (TIMESTAMP) ✅ Use this for date assignment
   - Same for all tokens in the extraction (metadata about our ingestion)
   - Should be cast to DATE for the pricing date: `extraction_date::date`
   
2. **`last_updated`** = When CoinGecko last updated (varies per token) ⚠️ Use for data quality only
   - Can be hours/days old for some tokens
   - Useful for identifying stale data, but NOT for date assignment
   
3. **Table type**: Point-in-time snapshot (not time-series)
   - Each extraction = one snapshot of all tokens' current state
   - Not a historical time-series like the historical pricing data
   
4. **Date strategy**: Store both yesterday and today explicitly in bronze
   - Yesterday's "current" price snapshot is valid for yesterday
   - Today's "current" price snapshot is valid for today
   - Store both dates explicitly to avoid the date assignment bug
   
5. **Naming**: Rename "realtime" → "latest_snapshot" for clarity
   - More accurate: represents latest point-in-time snapshot
   - Less misleading: doesn't imply real-time streaming data

