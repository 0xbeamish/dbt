--depends_on {{ ref("fact_quickswap_polygon_dex_swaps") }}
{{
    config(
        materialized="incremental",
        unique_key=["date", "pool"],
        incremental_strategy="delete+insert",
        snowflake_warehouse="QUICKSWAP"
    )
}}

{% set lookback_days = 7 %}

with prices as ({{get_coingecko_price_with_latest("polygon-ecosystem-token")}})
-- Get distinct pool addresses to filter out from trader count
-- Using CTE to avoid repeated full table scans
, pool_addresses as (
    select distinct pool
    from {{ ref("fact_quickswap_polygon_dex_swaps") }}
    {% if is_incremental() %}
    where block_timestamp::date >= (select max(date) - interval '{{ lookback_days }} days' from {{ this }})
    {% endif %}
)
select
    swaps.block_timestamp::date as date,
    'polygon' as chain,
    'quickswap' as app,
    'v2' as version,
    'DeFi' as category,
    swaps.pool,
    swaps.token_0,
    swaps.token_0_symbol,
    swaps.token_1,
    swaps.token_1_symbol,
    sum(swaps.trading_volume) as trading_volume,
    sum(swaps.trading_fees) as trading_fees,
    count(distinct
        case
            when pa.pool is null then swaps.sender
            else null
        end
    ) as unique_traders,
    sum(coalesce(swaps.gas_cost_native, 0)) as gas_cost_native,
    sum(coalesce(swaps.gas_cost_native * prices.price, 0)) as gas_cost_usd
from {{ ref("fact_quickswap_polygon_dex_swaps") }} swaps
left join prices on swaps.block_timestamp::date = prices.date
left join pool_addresses pa on swaps.sender = pa.pool
where swaps.block_timestamp::date is not null
{% if is_incremental() %}
    and swaps.block_timestamp::date >= (select max(date) - interval '{{ lookback_days }} days' from {{ this }})
{% endif %}
group by
    swaps.block_timestamp::date,
    swaps.pool,
    swaps.token_0,
    swaps.token_0_symbol,
    swaps.token_1,
    swaps.token_1_symbol
