{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
        database="hyperliquid",
        schema="core",
        alias="ez_metrics_by_quote_asset",
        tags=["ez_metrics"],
    )
}}

with distinct_tokens as (
    select distinct quote_asset as token
    from {{ ref('fact_hyperliquid_trades') }}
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
, spot_holders as (
    select date, base_asset as token, holder_dau
    from {{ ref('fact_hyperliquid_spot_holders_by_token') }}
)

SELECT 
    ds.date 
    , ds.token 
    , f.daily_active_addresses AS stablecoin_dau 
    , s.supply AS stablecoin_supply
    , pv.volume AS perp_volume 
    , sv.volume AS spot_volume 
    , total_open_interest.open_interest AS open_interest
    , spot_holders.holder_dau as p2p_stablecoin_token_holder_count
FROM date_spine ds
LEFT JOIN fundamentals f USING (date, token)
LEFT JOIN supply s USING (date, token)
LEFT JOIN total_open_interest USING (date, token)
LEFT JOIN spot_holders USING (date, token)
LEFT JOIN volume_by_quote_asset_and_trade_type pv
    ON ds.date = pv.date
    AND ds.token = pv.token
    AND pv.trade_type = 'perp'
LEFT JOIN volume_by_quote_asset_and_trade_type sv
    ON ds.date = sv.date
    AND ds.token = sv.token
    AND sv.trade_type = 'spot'
