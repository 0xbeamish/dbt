{{ config(
    alias="vw_coingecko_daily_token_observations_by_chain",
    materialized="view",
    database="GOLD",
    schema="COINGECKO_TOKEN_PRICES",
    snowflake_warehouse='NEXT_GEN_XL'
) }}

{#
    GOLD VIEW — chain-expanded pricing: `(price_date, chain, contract_address)`.
    Inner-joins the daily fact to `token_contracts` (current slice) so every token
    with a chain mapping fans out to all its chains at query time.

    Native coins naturally fall OUT of this view (F3): they have no row in
    `gold_coingecko_token_contracts`. For native-coin pricing, join the base fact
    directly on `coingecko_token_id`, using `gold_chains_metadata.gas_token_coingecko_id`
    as the bridge from `fact.chain` to the coingecko id.
#}

select
    p.price_date,
    c.chain,
    c.contract_address,
    c.token_symbol,
    c.decimals,
    p.coingecko_token_id,
    p.price_usd,
    p.market_cap_usd,
    p.total_volume_usd,
    p.circulating_supply,
    p.coingecko_observed_at,
    p.extraction_at,
    p.source_system
from {{ ref('gold_coingecko_daily_token_observations') }} p
inner join {{ ref('gold_coingecko_token_contracts') }} c
    on p.coingecko_token_id = c.coingecko_token_id
   and c.is_current = true
