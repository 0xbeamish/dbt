{{ config(
    alias="vw_coingecko_daily_token_observations_enriched",
    materialized="view",
    database="GOLD",
    schema="COINGECKO_TOKEN_PRICES",
    snowflake_warehouse='NEXT_GEN_XL'
) }}

{#
    GOLD VIEW — daily observations enriched with the CURRENT slice of the profile
    dim. ATH/ATL are read directly from the base fact, where they are
    point-in-time (populated only on days CG reported them, NULL otherwise — see
    silver_coingecko_daily_token_observations). Consumers who want a ratcheting
    "last-known" view of ATH/ATL can apply `LAST_VALUE IGNORE NULLS` over
    (coingecko_token_id ORDER BY price_date) at query time. For point-in-time
    profile resolution use `vw_coingecko_daily_token_observations_as_of`.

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
    p.ath_usd,
    p.ath_observed_at,
    p.atl_usd,
    p.atl_observed_at,
    p.coingecko_observed_at,
    p.extraction_at,
    p.source_system
from {{ ref('gold_coingecko_daily_token_observations') }} p
left join {{ ref('gold_coingecko_token_profile') }} prof
    on p.coingecko_token_id = prof.coingecko_token_id
   and prof.is_current = true
