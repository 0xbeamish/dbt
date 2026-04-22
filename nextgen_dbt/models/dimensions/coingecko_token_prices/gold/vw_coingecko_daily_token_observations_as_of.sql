{{ config(
    alias="vw_coingecko_daily_token_observations_as_of",
    materialized="view",
    database="GOLD",
    schema="COINGECKO_TOKEN_PRICES"
) }}

{#
    GOLD VIEW — daily observations with point-in-time SCD2 resolution.
    For each (coingecko_token_id, price_date), joins the profile + extremes row
    that was effective AT that price_date (not today's current row).

    Use this for historical analysis ("what did we know about Bitcoin on
    2022-06-15?"). For current-state enrichment use the `_enriched` view.
#}

select
    p.coingecko_token_id,
    p.price_date,
    p.price_usd,
    p.market_cap_usd,
    p.total_volume_usd,
    p.circulating_supply,
    prof.token_symbol,
    prof.token_name,
    prof.image_url,
    prof.max_supply,
    case
        when prof.max_supply is not null and p.price_usd is not null
            then p.price_usd * prof.max_supply
        else null
    end as fully_diluted_valuation_usd,
    ext.ath_usd,
    ext.ath_observed_at,
    ext.atl_usd,
    ext.atl_observed_at,
    p.coingecko_observed_at,
    p.extraction_at,
    p.source_system
from {{ ref('gold_coingecko_daily_token_observations') }} p
left join {{ ref('gold_coingecko_token_profile') }} prof
    on p.coingecko_token_id = prof.coingecko_token_id
   and p.price_date::timestamp_ntz >= prof.effective_start_ts
   and p.price_date::timestamp_ntz <  prof.effective_end_ts
left join {{ ref('gold_coingecko_token_extremes') }} ext
    on p.coingecko_token_id = ext.coingecko_token_id
   and p.price_date::timestamp_ntz >= ext.effective_start_ts
   and p.price_date::timestamp_ntz <  ext.effective_end_ts
