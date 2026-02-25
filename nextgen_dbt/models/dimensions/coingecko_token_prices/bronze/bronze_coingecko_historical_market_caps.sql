{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="coingecko_historical_market_caps",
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

-- Bronze layer: Process market_caps data from raw
-- Filters for market_caps data_type, converts timestamp to date, handles row_number() deduplication (takes oldest value per date)
-- Matches legacy fact_coingecko_token logic for market_caps
--
-- LEGACY MAPPING:
--   - Maps to: fact_coingecko_token.sql
--   - CTE: max_extraction (lines 2-4) - gets max extraction_date
--   - CTE: market_caps (lines 59-68) - converts timestamp to date, applies row_number() deduplication
--   - Final: Selects where rn=1 (oldest value per date) - matches legacy lines 93-96
--
-- INCREMENTAL PROCESSING:
--   - Gets max(extraction_date) from RAW table and filters to extraction_date = max(extraction_date) (only processes latest extraction)
--   - Converts timestamp_ms to date and deduplicates using row_number() (takes oldest value per date)
--   - Filters out existing (coingecko_id, date) pairs from Bronze table during incremental runs
--   - Unique Key: ["coingecko_id", "date"] - preserves all historical dates (not just latest extraction)
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Important: Only processes latest extraction_date from RAW, but preserves all historical dates in Bronze

with max_extraction as (
    select max(extraction_date) as max_date
    from {{ ref("raw_coingecko_token_market_caps") }}
),

market_caps_raw as (
    -- Use INNER JOIN to filter and flow extraction_date through CTEs
    select
        lower(r.coingecko_id) as coingecko_id,
        r.timestamp_ms,
        r.market_cap,
        r.extraction_date
    from {{ ref("raw_coingecko_token_market_caps") }} r
    where r.extraction_date = (select max_date from max_extraction)
        -- Data quality filters: filter out invalid rows
        and r.coingecko_id is not null
        and r.coingecko_id <> ''
        and r.timestamp_ms is not null
        and r.market_cap is not null
),

market_caps as (
    -- Flow extraction_date through (not used in ORDER BY - we order by observation timestamp, not extraction date)
    select
        coingecko_id,
        date(to_timestamp(timestamp_ms / 1000)) as date,
        market_cap,
        extraction_date,
        timestamp_ms,
        row_number() over (
            partition by coingecko_id, date(to_timestamp(timestamp_ms / 1000))
            order by to_timestamp(timestamp_ms / 1000)
        ) as rn
    from market_caps_raw
)

-- Final select: Join only rows where rn=1 (oldest value for each date)
-- CoinGecko returns multiple market_caps for each date,
-- but we only want the oldest one
select
    m.date,
    m.coingecko_id,
    m.market_cap as token_market_cap,
    m.extraction_date,
    m.timestamp_ms as coingecko_timestamp_ms,
    -- Metadata columns for debugging and lineage tracking (standardized order)
    'coingecko' as source_system,
    'raw_coingecko_token_market_caps' as source_table,
    current_timestamp::timestamp_ntz as row_created_at
from market_caps m
where m.rn = 1
{% if is_incremental() %}
    and (coingecko_id, date) not in (
        select coingecko_id, date from {{ this }}
    )
{% endif %}

