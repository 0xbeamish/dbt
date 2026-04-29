{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="coingecko_token_attributes_observed",
    materialized="incremental",
    unique_key=["coingecko_token_id", "observed_at"],
    incremental_strategy="merge",
    cluster_by=["observed_at", "coingecko_token_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="BRONZE",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false)
) }}

{#
    Bronze rebuild — daily observations of the attributes that feed the
    token_profile SCD2 dim and the daily fact's point-in-time attribute columns
    (via bronze_coingecko_daily_attributes_rollup). Exactly one row per
    (coingecko_token_id, extraction_date) — picks the most recent snapshot from
    that day.

    Sources the realtime JSON directly via `build_date_cte_filter` so only the
    most recent extraction window is parsed; avoids the 147 GB/day MERGE of the
    legacy `raw_coingecko_metrics_snapshots` path (F4 retires that pattern).
#}

with parsed_json as (
    select
        extraction_date,
        parse_json(source_json) as data
    from {{ source("PROD_LANDING", "raw_coingecko_token_realtime_data") }}
    where {{ build_date_cte_filter(date_column='extraction_date', lookback_days=lookback_days) }}
),
flattened as (
    select
        extraction_date,
        lower(value:"id"::string)                       as coingecko_token_id,
        value:"symbol"::string                          as token_symbol,
        value:"name"::string                            as token_name,
        value:"image"::string                           as image_url,
        value:"max_supply"::float                       as max_supply,
        value:"total_supply"::float                     as total_supply,
        value:"circulating_supply"::float               as circulating_supply,
        value:"market_cap_rank"::number                 as market_cap_rank,
        value:"fully_diluted_valuation"::float          as fully_diluted_valuation_usd,
        value:"ath"::float                              as ath_usd,
        value:"ath_date"::timestamp_ntz                 as ath_observed_at,
        value:"atl"::float                              as atl_usd,
        value:"atl_date"::timestamp_ntz                 as atl_observed_at,
        value:"price_change_24h"::float                 as price_change_24h_usd,
        {# CoinGecko returns percent magnitude (e.g. 5.42 for 5.42%); normalize to a ratio. #}
        value:"price_change_percentage_24h"::float / 100.0
                                                        as price_change_24h_ratio,
        value:"high_24h"::float                         as high_24h_usd,
        value:"low_24h"::float                          as low_24h_usd,
        value:"last_updated"::timestamp_ntz             as observed_at
    from parsed_json,
        lateral flatten(input => data) f
    where value:"id"::string is not null
      and value:"last_updated"::timestamp_ntz is not null
    {#
        Dedup on (coingecko_token_id, observed_at) to match the MERGE unique_key.
        With a 3-day lookback, consecutive extraction_dates routinely surface the
        same CoinGecko `last_updated` for slow-moving tokens — partitioning by
        extraction_date would pass all three rows through and collide at MERGE
        (Snowflake error 100090 — "Duplicate row detected during DML action").
        Tiebreaker picks the most recent extraction_date so downstream sees the
        freshest ingest metadata.
    #}
    qualify row_number() over (
        partition by lower(value:"id"::string), value:"last_updated"::timestamp_ntz
        order by extraction_date desc
    ) = 1
)

select
    coingecko_token_id,
    observed_at,
    extraction_date::timestamp_ntz                      as extraction_at,
    token_symbol,
    token_name,
    image_url,
    max_supply,
    total_supply,
    circulating_supply,
    market_cap_rank,
    fully_diluted_valuation_usd,
    ath_usd,
    ath_observed_at,
    atl_usd,
    atl_observed_at,
    price_change_24h_usd,
    price_change_24h_ratio,
    high_24h_usd,
    low_24h_usd,
    'coingecko_api'                                     as source_system,
    3                                                   as source_rank,
    current_timestamp::timestamp_ntz                    as ingested_at,
    current_timestamp::timestamp_ntz                    as row_created_at,
    current_timestamp::timestamp_ntz                    as row_updated_at
from flattened

{#
    No NOT IN filter: merge on unique_key already handles dedup. Source-side
    `build_date_cte_filter` in the parsed_json CTE scopes the JSON parse to the
    lookback window, so this select reads only recent extractions. A NOT IN
    subquery over {{ this }} would be an O(n) cross-check that duplicates what
    merge already does — the same antipattern this PR fixes in silver.
#}
