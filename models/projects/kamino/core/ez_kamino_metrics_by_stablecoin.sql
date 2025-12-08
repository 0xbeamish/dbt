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

SELECT 
    date,
    symbol as stablecoin,
    borrow_apy,
    supply_apy
FROM stablecoin_metrics
