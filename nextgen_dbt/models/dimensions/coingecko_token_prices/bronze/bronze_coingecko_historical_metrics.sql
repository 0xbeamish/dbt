{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="coingecko_historical_metrics",
    materialized="incremental",
    unique_key=["coingecko_id", "date"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'date')
    ],
    cluster_by=["date", "coingecko_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="BRONZE",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_dimensions", false),
    group="dimensions"
) }}

-- Bronze layer: Combine all bronze tables (prices, market_caps, volumes, circulating_supply)
-- Applies business logic filters (e.g., filter out problematic tokens)
-- Matches legacy fact_coingecko_token final output
-- This is business logic: combining provider-specific bronze tables and applying filters
--
-- LEGACY MAPPING:
--   - Maps to: fact_coingecko_token.sql final SELECT (lines 86-96)
--   - Joins: prices (p), market_caps (m), total_volumes (t), circulating_supply (c) using (coingecko_id, date)
--   - Filters: Legacy doesn't explicitly filter 'x0' here, but it's filtered in date_adjusted
--
-- INCREMENTAL PROCESSING:
--   - Joins all bronze tables (prices, market_caps, volumes, circulating_supply) on (coingecko_id, date)
--   - Applies business logic filters (e.g., filter out 'x0' token, null prices)
--   - Date-based filter: date >= dateadd(day, -lookback_days, sysdate()) (sysdate-aligned lookback)
--   - Unique Key: ["coingecko_id", "date"] - preserves all historical dates
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Rationale: Source lookback uses sysdate() to stay aligned with the target-side
--     incremental_predicates (also sysdate-based). Using max(date) from target caused duplicates
--     after pipeline gaps when the source reached back further than the target pred scanned.

select
    p.date,
    lower(p.coingecko_id) as coingecko_id,
    p.token_price_usd,
    m.token_market_cap,
    t.token_h24_volume_usd,
    c.token_circulating_supply,
    -- Use extraction_date from prices (should be same across all tables from same extraction)
    coalesce(p.extraction_date, m.extraction_date, t.extraction_date, c.extraction_date) as extraction_date,
    -- Use timestamp_ms from prices (should be same across all tables from same extraction)
    p.coingecko_timestamp_ms,
    -- Metadata columns for debugging and lineage tracking (standardized order)
    coalesce(p.source_system, m.source_system, t.source_system, c.source_system, 'coingecko') as source_system,
    'bronze_coingecko_historical_metrics' as source_table,  -- This table combines multiple sources
    current_timestamp::timestamp_ntz as row_created_at
from {{ ref("bronze_coingecko_historical_prices") }} p
join {{ ref("bronze_coingecko_historical_market_caps") }} m using (coingecko_id, date)
join {{ ref("bronze_coingecko_historical_volumes") }} t using (coingecko_id, date)
left join {{ ref("bronze_coingecko_token_circulating_supply") }} c using (coingecko_id, date)
where
    p.coingecko_id != 'x0'  -- Filter out problematic token with invalid supply
    and p.token_price_usd is not null
{% if is_incremental() %}
    and p.date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
{% endif %}

