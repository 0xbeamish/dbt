{{ config(
    alias="vw_coingecko_daily_token_observations_as_of",
    materialized="view",
    database="GOLD",
    schema="COINGECKO_TOKEN_PRICES",
    snowflake_warehouse='NEXT_GEN_XL'
) }}

{#
    GOLD VIEW — daily observations with point-in-time SCD2 profile resolution.
    For each (coingecko_token_id, price_date), joins the profile row that was
    effective AT that price_date (not today's current row). ATH/ATL are read
    directly from the base fact, where they are point-in-time (populated only
    on days CG reported them, NULL otherwise — see
    silver_coingecko_daily_token_observations). This matches the as-of intent:
    the value CG reported on that exact date, no forward-fill.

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
   and p.price_date::timestamp_ntz >= prof.effective_start_ts
   and p.price_date::timestamp_ntz <  prof.effective_end_ts
