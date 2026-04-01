{{
    config(
        materialized='table',
        snowflake_warehouse='ETHENA',
        database='ethena',
        schema='core',
        alias='ez_metrics_by_token',
        tags=["ai_agent_enabled", "production"]
    )
}}

WITH 
    usde_tvl AS (
        SELECT
            date
            , LOWER(token) AS token
            , tvl
        FROM {{ ref("fact_usde_supply_tvl") }}
    )
    , usdtb_tvl AS (
        SELECT
            date
            , LOWER(token) AS token
            , tvl
        FROM {{ ref("fact_usdtb_supply_tvl") }}
    )
    , reserve_fund_tvl AS (
        SELECT
            date
            , LOWER(symbol) AS token
            , SUM(balance) AS balance
            , SUM(balance_native) AS balance_native
        FROM {{ ref("fact_ethena_reserve_fund") }}
        GROUP BY 1, 2
    )
    , date_token_spine AS (
        SELECT DISTINCT
            date
            , LOWER(token) AS token
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (
            SELECT distinct LOWER(token) AS token
            FROM usde_tvl
            UNION ALL
            SELECT distinct LOWER(token) AS token
            FROM usdtb_tvl
            UNION ALL
            SELECT distinct LOWER(token) AS token
            FROM reserve_fund_tvl
        )
        WHERE date >= '2023-11-20' and date < to_date(sysdate())
    )
SELECT
    dts.date
    , dts.token
    , COALESCE(usde_tvl.tvl, 0) + COALESCE(usdtb_tvl.tvl, 0) AS tvl
    , COALESCE(reserve_fund_tvl.balance, 0) AS reserve_fund_balance
    , COALESCE(reserve_fund_tvl.balance_native, 0) AS reserve_fund_balance_native
FROM date_token_spine dts
LEFT JOIN usde_tvl ON usde_tvl.date = dts.date AND LOWER(usde_tvl.token) = LOWER(dts.token)
LEFT JOIN usdtb_tvl ON usdtb_tvl.date = dts.date AND LOWER(usdtb_tvl.token) = LOWER(dts.token)
LEFT JOIN reserve_fund_tvl ON reserve_fund_tvl.date = dts.date AND LOWER(reserve_fund_tvl.token) = LOWER(dts.token)
WHERE dts.token IS NOT NULL
    AND {{ filter_null_metrics(['usde_tvl', 'usdtb_tvl', 'reserve_fund_tvl']) }}