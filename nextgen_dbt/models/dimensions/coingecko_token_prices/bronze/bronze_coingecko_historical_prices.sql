{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="coingecko_historical_prices",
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

-- Bronze layer: Process prices data from raw
-- Converts timestamp to date, handles row_number() deduplication (takes oldest value per date)
-- Matches legacy fact_coingecko_token logic for prices
--
-- LEGACY MAPPING:
--   - Maps to: fact_coingecko_token.sql
--   - CTE: max_extraction (lines 2-4) - gets max extraction_date
--   - CTE: prices (lines 48-57) - converts timestamp to date, applies row_number() deduplication
--   - Final: Selects where rn=1 (oldest value per date) - matches legacy lines 93-96
--
-- INCREMENTAL PROCESSING:
--   - Gets max(extraction_date) from RAW table and filters to extraction_date = max(extraction_date) (only processes latest extraction)
--   - Converts timestamp_ms to date and deduplicates using row_number() (takes oldest value per date)
--   - Filters out existing (coingecko_id, date) pairs from Bronze table during incremental runs
--   - Unique Key: ["coingecko_id", "date"] - preserves all historical dates (not just latest extraction)
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--   - Important: Bronze only processes latest extraction_date from RAW (never processes historical extraction_dates),
--     but processes ALL dates from that latest extraction_date (e.g., if latest extraction has dates 2025-01-01 through 2025-01-10, Bronze processes all of them)

with max_extraction as (
    -- Legacy: fact_coingecko_token.sql max_extraction CTE (lines 2-4)
    select max(extraction_date) as max_date
    from {{ ref("raw_coingecko_token_prices") }}
),

prices_raw as (
    -- Legacy: fact_coingecko_token.sql prices CTE filtering (lines 48-57, filtered by max_extraction)
    select
        lower(r.coingecko_id) as coingecko_id,
        r.timestamp_ms,
        r.price_usd,
        r.extraction_date
    from {{ ref("raw_coingecko_token_prices") }} r
    where r.extraction_date = (select max_date from max_extraction)
        -- Data quality filters: filter out invalid rows
        and r.coingecko_id is not null
        and r.coingecko_id <> ''
        and r.timestamp_ms is not null
        and r.price_usd is not null
),

prices as (
    -- Legacy: fact_coingecko_token.sql prices CTE (lines 48-57) - date conversion and row_number() deduplication
    -- Flow extraction_date and timestamp_ms through (not used in ORDER BY - we order by observation timestamp, not extraction date)
    select
        coingecko_id,
        date(to_timestamp(timestamp_ms / 1000)) as date,
        price_usd,
        extraction_date,
        timestamp_ms,
        row_number() over (
            partition by coingecko_id, date(to_timestamp(timestamp_ms / 1000))
            order by to_timestamp(timestamp_ms / 1000)
        ) as rn
    from prices_raw
)

-- Legacy: fact_coingecko_token.sql final SELECT (lines 86-96) - selects where rn=1 (oldest value per date)
-- CoinGecko returns multiple prices for each date, but we only want the oldest one
select
    p.date,
    p.coingecko_id,
    p.price_usd as token_price_usd,
    p.extraction_date,
    p.timestamp_ms as coingecko_timestamp_ms,
    -- Metadata columns for debugging and lineage tracking (standardized order)
    'coingecko' as source_system,
    'raw_coingecko_token_prices' as source_table,
    current_timestamp::timestamp_ntz as row_created_at
from prices p
where p.rn = 1
{% if is_incremental() %}
    and (coingecko_id, date) not in (
        select coingecko_id, date from {{ this }}
    )
{% endif %}

