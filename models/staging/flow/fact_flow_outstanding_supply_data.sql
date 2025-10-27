{{ config(materialized="table", snowflake_warehouse="FLOW") }}


-- https://flow.com/flow-tokenomics/technical-overview
-- https://tokenomist.ai/flow
SELECT 
    date,
    CASE WHEN date > '2021-09-30'
        THEN 250000000
        ELSE 0
    END as unlocked_dapper_allocation,
    1250000000 + SUM(emissions_native) OVER (ORDER BY date) AS total_supply_native,
    1250000000 + SUM(emissions_native) OVER (ORDER BY date) - 400200000 as outstanding_supply_native,
    SUM(emissions_native) OVER (ORDER BY date) + SUM(premine_unlocks_native) OVER (ORDER BY date)
    + unlocked_dapper_allocation as circulating_supply_native
FROM {{ ref("fact_flow_daily_supply_data") }}