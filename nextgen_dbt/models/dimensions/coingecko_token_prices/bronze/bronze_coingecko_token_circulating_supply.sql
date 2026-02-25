{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="coingecko_token_circulating_supply",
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

-- Bronze layer: Process circulating supply data from raw
-- Converts timestamp to date, handles row_number() deduplication (takes oldest value per date)
-- Matches legacy fact_coingecko_token logic for circulating supply
--
-- LEGACY MAPPING:
--   - Maps to: fact_coingecko_token.sql
--   - CTE: max_extraction_circulating_supply (lines 20-22) - gets max extraction_date
--   - CTE: circulating_supply (lines 30-39) - converts timestamp to date, applies row_number() deduplication
--   - Final: Selects where rn=1 (oldest value per date) - matches legacy lines 93-96
--   - Note: Legacy filtered by existing tokens in gold table (lines 41-46), but that creates circular dependency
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
    from {{ ref("raw_coingecko_token_circulating_supply") }}
),

circulating_supply_raw as (
    select
        lower(r.coingecko_id) as coingecko_id,
        r.timestamp_ms,
        r.circulating_supply,
        r.extraction_date
    from {{ ref("raw_coingecko_token_circulating_supply") }} r
    where r.extraction_date = (select max_date from max_extraction)
        -- Data quality filters: filter out invalid rows
        and r.coingecko_id is not null
        and r.coingecko_id <> ''
        and r.timestamp_ms is not null
        and r.circulating_supply is not null
),

circulating_supply as (
    -- Flow extraction_date and timestamp_ms through (not used in ORDER BY - we order by observation timestamp, not extraction date)
    select
        coingecko_id,
        date(to_timestamp(timestamp_ms / 1000)) as date,
        circulating_supply,
        extraction_date,
        timestamp_ms,
        row_number() over (
            partition by coingecko_id, date(to_timestamp(timestamp_ms / 1000))
            order by to_timestamp(timestamp_ms / 1000)
        ) as rn
    from circulating_supply_raw
    -- Note: Legacy filtered by existing tokens in gold table, but that creates circular dependency
    -- For nextgen, include all tokens from circulating supply data
)

-- Final select: Join only rows where rn=1 (oldest value for each date)
-- CoinGecko returns multiple circulating_supply values for each date,
-- but we only want the oldest one
select
    c.date,
    c.coingecko_id,
    c.circulating_supply as token_circulating_supply,
    c.extraction_date,
    c.timestamp_ms as coingecko_timestamp_ms,
    -- Metadata columns for debugging and lineage tracking (standardized order)
    'coingecko' as source_system,
    'raw_coingecko_token_circulating_supply' as source_table,
    current_timestamp::timestamp_ntz as row_created_at
from circulating_supply c
where c.rn = 1
{% if is_incremental() %}
    and (coingecko_id, date) not in (
        select coingecko_id, date from {{ this }}
    )
{% endif %}

