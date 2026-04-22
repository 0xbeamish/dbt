{{ config(
    alias="vw_coingecko_daily_token_observations_enriched",
    materialized="view",
    database="GOLD",
    schema="COINGECKO_TOKEN_PRICES"
) }}

{#
    GOLD VIEW — daily observations enriched with the CURRENT slice of the profile
    + extremes dims. For historical point-in-time enrichment use
    `vw_coingecko_daily_token_observations_as_of`.

    `fully_diluted_valuation_usd` is derived here (price_usd * max_supply from the
    current profile) rather than materialized on the base fact, per Peter §Q2.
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
   and prof.is_current = true
left join {{ ref('gold_coingecko_token_extremes') }} ext
    on p.coingecko_token_id = ext.coingecko_token_id
   and ext.is_current = true
