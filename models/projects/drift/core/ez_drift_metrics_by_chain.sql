{{
    config(
        materialized="table",
        snowflake_warehouse="DRIFT",
        database="drift",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}
WITH drift_data AS (
    SELECT 
        block_date AS date,
        SUM(IFF(market_type = 1, total_taker_fee, 0)) AS perp_fees,
        SUM(IFF(market_type = 1, total_revenue, 0)) AS perp_revenue,
        SUM(IFF(market_type = 1, total_volume, 0)) AS perp_trading_volume,
        SUM(IFF(market_type = 0, total_revenue, 0)) AS spot_fees,
        SUM(IFF(market_type = 0, total_taker_fee, 0)) AS spot_revenue,
        SUM(IFF(market_type = 0, total_volume, 0)) AS spot_trading_volume
    FROM {{ ref("fact_drift_parsed_logs") }}
    GROUP BY
        block_date
)
, date_spine AS (
    SELECT
        date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= (SELECT MIN(block_date) FROM {{ ref("fact_drift_parsed_logs") }})
    AND date < to_date(sysdate())
)
select
    ds.date
    , 'drift' as app
    , 'DeFi' as category
    , 'solana' as chain
    , dd.perp_trading_volume as trading_volume

    -- Standardized metrics
    , dd.perp_trading_volume as perp_volume
    , dd.spot_trading_volume as spot_volume
    
    -- Cashflow metrics
    , dd.perp_fees
    , dd.spot_fees
    , coalesce(dd.perp_fees, 0) + coalesce(dd.spot_fees, 0) as fees
from date_spine ds
left join drift_data dd using (date)
where ds.date < to_date(sysdate())