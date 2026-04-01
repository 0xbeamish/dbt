{{
    config(
        materialized="table",
        snowflake_warehouse="KAMINO",
        database="kamino",
        schema="core",
        alias="ez_metrics_by_stablecoin",
        tags=["ai_agent_enabled", "production"]
    )
}}

with stablecoin_metrics as (
    SELECT
        date
        , symbol AS stablecoin
        , sum(borrow_interest_apy/100) as borrow_apy
        , sum(supply_interest_apy/100) as supply_apy
    FROM {{ ref("agg_kamino_metrics_by_token_daily") }}
    WHERE symbol in ('USDC', 'CASH', 'EURC', 'USDT', 'PYUSD', 'USDe', 'USDG', 'AUSD', 'syrupUSDC', 'USDS', 'USDH', 'FDUSD')
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=['stablecoin_metrics'],
        column_name='stablecoin'
    ) }}
)

SELECT
    date_spine.date,
    date_spine.stablecoin,
    stablecoin_metrics.borrow_apy,
    stablecoin_metrics.supply_apy
FROM date_spine
LEFT JOIN stablecoin_metrics ON date_spine.date = stablecoin_metrics.date AND date_spine.stablecoin = stablecoin_metrics.stablecoin
