{{ config(materialized="table", snowflake_warehouse="HYPERLIQUID") }}

with perp_tvl as (
    select date, tvl as perp_tvl
    from {{ ref('fact_hyperliquid_perp_tvl') }}
)

, spot_tvl as (
    select date, tvl as spot_tvl
    from {{ ref('fact_hyperliquid_spot_tvl') }}
)

, combined as (
    select
        coalesce(perp.date, spot.date) as date,
        coalesce(perp.perp_tvl, 0) as perp_tvl,
        coalesce(spot.spot_tvl, 0) as spot_tvl,
        coalesce(perp.perp_tvl, 0) + coalesce(spot.spot_tvl, 0) as tvl
    from perp_tvl perp
    full outer join spot_tvl spot on perp.date = spot.date
)

select
    date,
    perp_tvl,
    spot_tvl,
    tvl,
    'hyperliquid' as app,
    'hyperliquid' as chain,
    'DeFi' as category
from combined
where date < to_date(sysdate())
order by date desc
