{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
        database="hyperliquid",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with distinct_tokens as (
    select distinct base_asset as token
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
, perp_volume_data as (
    select date, trading_volume as perp_volume, token
    from {{ ref("fact_hyperliquid_perp_volume") }}
)
, open_interest_data as (
    select date, open_interest, token
    from {{ ref("fact_hyperliquid_open_interest") }}
)
, oi_and_funding_data as (
    select date, symbol as token, open_interest
    from {{ ref("fact_hyperliquid_oi_and_funding") }}
)
, daily_transactions_data as (
    select date, count(*) as trades, base_asset as token
    from {{ ref("fact_hyperliquid_perp_trades") }}
    group by date, base_asset
)
, unique_traders_data as (
    select date, total_unique_traders, token
    from {{ ref("fact_hyperliquid_perp_dau") }}
)
, trading_fees as (
    select *
    from {{ ref('fact_hyperliquid_trading_fees_by_token' )}}
)
, volume_by_base_asset_and_trade_type as (
    select date, token, trade_type, volume
    from {{ ref('fact_hyperliquid_volume_by_base_asset_and_trade_type' )}}
)
, holders as (
    select date, token, holder_dau
    from {{ ref('fact_hyperliquid_holders_by_token') }}
)

, funding_rates as (
    select date, symbol as token, funding_rate
    from {{ ref('fact_hyperliquid_oi_and_funding') }}
)
, liquidation_data as (
    select date, token, liquidation
    from {{ ref("fact_hyperliquid_liquidation") }}
)

, pivoted_depth AS (
    SELECT *
    FROM (
        SELECT 
        DAY,
        DEPTH,
        BP
        FROM {{ ref('fact_hyperliquid_depth') }}
    )
    PIVOT (
        MAX(DEPTH)
        FOR BP IN (1, 2, 3)
    )
)
, depth AS (
    SELECT 
        DAY as date,
        'BTC' as token,
        "1" as depth_1bps,
        "2" as depth_2bps,
        "3" as depth_3bps
    FROM pivoted_depth
)

select
    ds.date
    , 'hyperliquid' as artemis_id
    , ds.token as token

    -- Usage data
    , unique_traders_data.total_unique_traders as perp_dau
    , daily_transactions_data.trades as perp_txns
    , liquidation_data.liquidation as perp_liquidation
    -- for usdc and usdt0, need to use quote asset volume
    , case
        when ds.token IN ('USDC', 'USDT0') then pv.volume
        else perp_volume_data.perp_volume 
    end as perp_volume
    , sv.volume as spot_volume
    -- Financial Metrics
    , trading_fees.fees as fees

    -- Bespoke Metrics
    , coalesce(open_interest_data.open_interest, oi_and_funding_data.open_interest) as open_interest
    , holders.holder_dau as token_holder_count
    , funding_rates.funding_rate
    , depth.depth_1bps
    , depth.depth_2bps
    , depth.depth_3bps
from date_spine ds
left join unique_traders_data
    on ds.date = unique_traders_data.date
    and ds.token = unique_traders_data.token
left join perp_volume_data
    on ds.date = perp_volume_data.date
    and ds.token = perp_volume_data.token
left join open_interest_data
    on ds.date = open_interest_data.date
    and ds.token = open_interest_data.token
left join oi_and_funding_data
    on ds.date = oi_and_funding_data.date
    and ds.token = oi_and_funding_data.token
left join daily_transactions_data
    on ds.date = daily_transactions_data.date
    and ds.token = daily_transactions_data.token
left join liquidation_data
    on ds.date = liquidation_data.date
    and ds.token = liquidation_data.token
left join trading_fees
    on ds.date = trading_fees.date
    and ds.token = trading_fees.token
left join holders
    on ds.date = holders.date
    and ds.token = holders.token
left join volume_by_base_asset_and_trade_type sv
    on ds.date = sv.date
    and ds.token = sv.token
    and sv.trade_type = 'spot'
left join volume_by_base_asset_and_trade_type pv
    on ds.date = pv.date
    and ds.token = pv.token
    and pv.trade_type = 'perp'
left join funding_rates
    on ds.date = funding_rates.date
    and ds.token = funding_rates.token
left join depth
    on ds.date = depth.date
    and ds.token = depth.token
where ds.date < to_date(sysdate())
    and {{ filter_null_metrics(['unique_traders_data', 'perp_volume_data', 'open_interest_data', 'oi_and_funding_data', 'daily_transactions_data', 'liquidation_data', 'trading_fees', 'holders', 'sv', 'pv', 'funding_rates', 'depth']) }}
