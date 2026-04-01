{{
    config(
        materialized='table',
        snowflake_warehouse='ETHENA',
        database='ethena',
        schema='core',
        alias='ez_metrics_by_category',
        tags=["ai_agent_enabled", "production"]
    )
}}

SELECT
    date
    , 'USDe' AS category
    , 0 AS staking_revenue
    , SUM(net_deposits_native) AS net_deposits_native
    , SUM(net_deposits) AS net_deposits
    , SUM(net_mints_native) AS net_mints_native
    , SUM(mean_deposit) AS mean_deposit
    , SUM(median_deposit) AS median_deposit
    , SUM(mean_withdrawal) AS mean_withdrawal
    , SUM(median_withdrawal) AS median_withdrawal
    , SUM(tvl_native) AS tvl_native
    , SUM(tvl) AS tvl 
    , SUM(usde_supply_native) AS stablecoin_total_supply
FROM {{ ref("fact_usde_supply_tvl") }}
GROUP BY 1, 2

UNION ALL 

SELECT
    date
    , 'USDtb' AS category
    , 0 AS staking_revenue
    , SUM(net_deposits_native) AS net_deposits_native
    , SUM(net_deposits) AS net_deposits
    , SUM(mean_deposit) AS mean_deposit
    , SUM(median_deposit) AS median_deposit
    , SUM(mean_withdrawal) AS mean_withdrawal
    , SUM(median_withdrawal) AS median_withdrawal
    , SUM(net_mints_native) AS net_mints_native
    , SUM(tvl_native) AS tvl_native
    , SUM(tvl) AS tvl 
    , SUM(usdtb_supply_native) AS stablecoin_total_supply
FROM {{ ref("fact_usdtb_supply_tvl") }}
GROUP BY 1, 2

UNION ALL 

SELECT
    date
    , 'sUSDe' AS category
    , SUM(staking_revenue) AS staking_revenue
    , SUM(net_deposits_native) AS net_deposits_native
    , SUM(net_deposits) AS net_deposits
    , SUM(net_mints_native) AS net_mints_native
    , SUM(mean_deposit) AS mean_deposit
    , SUM(median_deposit) AS median_deposit
    , SUM(mean_withdrawal) AS mean_withdrawal
    , SUM(median_withdrawal) AS median_withdrawal
    , SUM(tvl_native) AS tvl_native
    , SUM(tvl) AS tvl 
    , SUM(susde_supply_native) AS stablecoin_total_supply
FROM {{ ref("fact_susde_supply_tvl") }}
GROUP BY 1, 2
