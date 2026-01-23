{{
    config(
        materialized="table",
        snowflake_warehouse="KAMINO",
        database="kamino",
        schema="core",
        alias="ez_metrics_by_stablecoin",
    )
}}

with stablecoin_metrics as (
    SELECT
        date
        , symbol
        , sum(borrow_interest_apy/100) as borrow_apy
        , sum(supply_interest_apy/100) as supply_apy
    FROM {{ ref("agg_kamino_metrics_by_token_daily") }}
    WHERE symbol in ('USDC', 'CASH', 'EURC', 'USDT', 'PYUSD', 'USDe', 'USDG', 'AUSD', 'syrupUSDC', 'USDS', 'USDH', 'FDUSD')
    GROUP BY 1, 2
)
, date_spine as (
    SELECT date_spine.date, dimensions.stablecoin
    FROM {{ ref('dim_date_spine') }} date_spine
    CROSS JOIN (SELECT DISTINCT symbol as stablecoin FROM stablecoin_metrics) dimensions
    WHERE date_spine.date >= (SELECT MIN(date) FROM stablecoin_metrics)
)

SELECT
    date_spine.date,
    date_spine.stablecoin,
    stablecoin_metrics.borrow_apy,
    stablecoin_metrics.supply_apy
FROM date_spine
LEFT JOIN stablecoin_metrics ON date_spine.date = stablecoin_metrics.date AND date_spine.stablecoin = stablecoin_metrics.symbol
