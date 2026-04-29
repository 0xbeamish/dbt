{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="coingecko_daily_observations",
    materialized="incremental",
    unique_key=["coingecko_token_id", "price_date"],
    incremental_strategy="merge",
    cluster_by=["price_date", "coingecko_token_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="BRONZE",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false)
) }}

{#
    Bronze — pure T+1-shifted daily price feed. One row per
    (coingecko_token_id, price_date). Consolidates the four historical
    CoinGecko price-adjacent measures (price, market_cap, volume,
    circulating_supply) from the upstream date-adjusted bronze.

    Attribute columns (FDV, ATH, etc.) DO NOT live here — they have their own
    staging model `bronze_coingecko_daily_attributes_rollup`. Silver composes
    the two via date-spine + per-attribute across-day rules per the
    2026-04-21 consensus synthesis.

    `price_feed_hash` covers the 4 price columns only; silver passes it
    through so `create_coingecko_correction_bridge` can detect upstream
    price drift. Silver's `price_observation_hash` covers the full 15-column
    post-rules surface and is the consumer-facing canonical hash.

    Bolton-strict naming (F2): coingecko_token_id, price_usd, total_volume_usd,
    price_date, coingecko_observed_at, extraction_at.
#}

select
    lower(coingecko_id)                  as coingecko_token_id,
    date                                 as price_date,
    shifted_token_price_usd              as price_usd,
    shifted_token_market_cap             as market_cap_usd,
    shifted_token_h24_volume_usd         as total_volume_usd,
    shifted_token_circulating_supply     as circulating_supply,
    md5(concat_ws('|',
        coalesce(round(shifted_token_price_usd, 10)::varchar, ''),
        coalesce(round(shifted_token_market_cap, 2)::varchar, ''),
        coalesce(round(shifted_token_h24_volume_usd, 2)::varchar, ''),
        coalesce(round(shifted_token_circulating_supply, 6)::varchar, '')
    )) as price_feed_hash,
    extraction_date::timestamp_ntz       as extraction_at,
    to_timestamp_ntz(coingecko_timestamp_ms / 1000)
                                         as coingecko_observed_at,
    'coingecko_api'                      as source_system,
    'bronze_coingecko_historical_metrics_date_adjusted'
                                         as source_table,
    current_timestamp::timestamp_ntz     as row_created_at,
    current_timestamp::timestamp_ntz     as row_updated_at
from {{ ref("bronze_coingecko_historical_metrics_date_adjusted") }}
where shifted_token_price_usd is not null
{% if is_incremental() %}
    and date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
{% endif %}
