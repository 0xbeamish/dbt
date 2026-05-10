{{ config(
    alias="coingecko_daily_attributes_rollup",
    materialized="view",
    database="BRONZE",
    schema="COINGECKO_TOKEN_PRICES",
    snowflake_warehouse='NEXT_GEN_XL'
) }}

{#
    Bronze staging — collapses intraday attribute observations from
    `bronze_coingecko_token_attributes_observed` to exactly one row per
    (coingecko_token_id, observation_date). Uses the last-observation-of-day
    rule (`QUALIFY row_number() OVER (partition by coingecko_token_id,
    date(observed_at) ORDER BY observed_at DESC) = 1`) — the within-day
    semantics synthesized by the Peter/Bolton/Porter consensus loop
    (2026-04-21). Downstream silver composes this with the daily price feed
    and applies across-day persistence rules per-attribute.

    Grain: unique on `(coingecko_token_id, observation_date)`.

    `rollup_hash` covers the 11 attribute columns; silver passes it through
    so `create_coingecko_correction_bridge` can detect upstream attribute
    drift in the same query that detects price drift.
#}

select
    coingecko_token_id,
    date(observed_at)                     as observation_date,
    observed_at,
    extraction_at,
    total_supply,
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
    md5(concat_ws('|',
        coalesce(round(total_supply, 6)::varchar, ''),
        coalesce(market_cap_rank::varchar, ''),
        coalesce(round(fully_diluted_valuation_usd, 2)::varchar, ''),
        coalesce(round(ath_usd, 10)::varchar, ''),
        coalesce(ath_observed_at::varchar, ''),
        coalesce(round(atl_usd, 10)::varchar, ''),
        coalesce(atl_observed_at::varchar, ''),
        coalesce(round(price_change_24h_usd, 10)::varchar, ''),
        coalesce(round(price_change_24h_ratio, 10)::varchar, ''),
        coalesce(round(high_24h_usd, 10)::varchar, ''),
        coalesce(round(low_24h_usd, 10)::varchar, '')
    ))                                    as rollup_hash,
    source_system,
    source_rank,
    ingested_at
from {{ ref('bronze_coingecko_token_attributes_observed') }}
qualify row_number() over (
    partition by coingecko_token_id, date(observed_at)
    order by observed_at desc nulls last
) = 1
