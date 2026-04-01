{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
        database="hyperliquid",
        schema="core",
        alias="ez_metrics_by_quote_asset",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with distinct_tokens as (
    select distinct quote_asset as token
    from {{ ref('fact_hyperliquid_trades') }}
    union 
    select distinct(base_asset) as token
    from {{ ref('fact_hyperliquid_trades') }}
    where base_asset like '%USD%'
    union 
    select 'USDH' as token -- hasn't been traded as quote or base asset yet
)
, date_spine AS (
    select 
        ds.date 
        , dt.token
    from {{ ref('dim_date_spine') }} ds
    cross join distinct_tokens dt 
    where ds.date >= '2023-06-13'
    and ds.date < to_date(sysdate())
    order by 1
)
, fundamentals AS (
    select *
    from {{ ref('fact_hyperliquid_fundamentals_by_token' )}}
)
, supply as (
    select date, token, supply
    from {{ ref('fact_hyperliquid_supply_by_token' )}}
)
, volume_by_quote_asset_and_trade_type as (
    select date, token, trade_type, volume
    from {{ ref('fact_hyperliquid_volume_by_quote_asset_and_trade_type' )}}
)
, total_open_interest as (
    select 
        date 
        , 'USDC' as token 
        , sum(open_interest) as open_interest
    from {{ ref("fact_hyperliquid_open_interest") }}
    group by 1, 2
)
, holders as (
    select date, token, holder_dau
    from {{ ref('fact_hyperliquid_holders_by_token') }}
)

SELECT 
    ds.date 
    , ds.token 
    , f.daily_active_addresses AS stablecoin_dau 
    , s.supply AS stablecoin_supply
    , pv.volume AS perp_volume 
    , sv.volume AS spot_volume 
    , total_open_interest.open_interest AS open_interest
    , holders.holder_dau as p2p_stablecoin_token_holder_count
FROM date_spine ds
LEFT JOIN fundamentals f 
    ON ds.date = f.date
    AND LOWER(ds.token) = LOWER(f.token)
LEFT JOIN supply s 
    ON ds.date = s.date
    AND LOWER(ds.token) = LOWER(s.token)
LEFT JOIN total_open_interest 
    ON ds.date = total_open_interest.date
    AND LOWER(ds.token) = LOWER(total_open_interest.token)
LEFT JOIN holders 
    ON ds.date = holders.date
    AND LOWER(ds.token) = LOWER(holders.token)
LEFT JOIN volume_by_quote_asset_and_trade_type pv
    ON ds.date = pv.date
    AND LOWER(ds.token) = LOWER(pv.token)
    AND pv.trade_type = 'perp'
LEFT JOIN volume_by_quote_asset_and_trade_type sv
    ON ds.date = sv.date
    AND LOWER(ds.token) = LOWER(sv.token)
    AND sv.trade_type = 'spot'
