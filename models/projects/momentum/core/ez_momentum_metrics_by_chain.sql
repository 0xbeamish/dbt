{{
    config(
        enabled=false,
        materialized="table",
        snowflake_warehouse="MOMENTUM",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}


WITH
    date_spine AS(
        SELECT
            date, 'sui' AS chain
        FROM {{ ref("dim_date_spine") }}
        WHERE date < to_date(sysdate())
            AND date >= (SELECT MIN(date) FROM {{ ref("fact_raw_momentum_spot_swaps") }})
    )
    , spot_trading_volume AS (
        SELECT date, 'sui' AS chain, SUM(volume_usd) AS spot_dex_volumes
        FROM {{ ref("fact_momentum_spot_volume") }}
        GROUP BY 1, 2
    )
    , spot_dau_txns AS (
        SELECT date, 'sui' AS chain, daily_dau AS dau, daily_txns AS txns
        FROM {{ ref("fact_momentum_spot_dau_txns") }}
        QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY date DESC) = 1
    )
    , spot_fees_revenue AS (
        SELECT date, 'sui' AS chain, SUM(fees) AS fees, SUM(service_fee_allocation) AS service_fee_allocation, SUM(foundation_fee_allocation) AS foundation_fee_allocation
        FROM {{ ref("fact_momentum_spot_fees_revenue") }}
        GROUP BY 1, 2
    )
    , tvl AS (
        SELECT date, 'sui' AS chain, SUM(tvl) AS tvl
        FROM {{ ref("fact_momentum_spot_tvl") }}
        GROUP BY 1, 2
    )
select
    date
    , chain
    , 'momentum' as artemis_id

    -- Standardized Metrics
    
    -- Usage Metrics
    , spot_dau_txns.dau as spot_dau
    , spot_dau_txns.txns as spot_txns
    , spot_trading_volume.spot_dex_volumes as spot_volume

    --Fee Metrics
    , spot_fees_revenue.fees as spot_fees
    , spot_fees_revenue.fees as fees
    , spot_fees_revenue.service_fee_allocation as service_fee_allocation
    , spot_fees_revenue.foundation_fee_allocation as foundation_fee_allocation


    -- Crypto Metrics
    , tvl.tvl as tvl
FROM date_spine
LEFT JOIN spot_trading_volume USING(date, chain)
LEFT JOIN spot_dau_txns USING(date, chain)
LEFT JOIN spot_fees_revenue USING(date, chain)
LEFT JOIN tvl USING(date, chain)