{{
    config(
        materialized='table',
        snowflake_warehouse='MAPLE',
    )
}}

WITH 
    maple_treasury_revenue AS (
        SELECT 
            date
            , token
            , pool_name
            , SUM(revenue) as revenue
            , SUM(revenue_native) as revenue_native
        FROM {{ ref('fact_maple_treasury_revenue') }}
        GROUP BY 1, 2, 3
    )

    , maple_fees AS (
        SELECT 
            date
            , asset AS token 
            , pool_name
            , SUM(platform_management_fee_native) + SUM(platform_service_fee_native) as revenue_native
            , SUM(platform_management_fee) + SUM(platform_service_fee) as revenue
        FROM {{ ref('fact_maple_fees') }}
        GROUP BY 1, 2, 3
    )

SELECT 
    COALESCE(mt.date, mf.date) as date
    , COALESCE(mt.token, mf.token) as token
    , COALESCE(mt.pool_name, mf.pool_name) as pool_name
    , COALESCE(mt.revenue, 0) + COALESCE(mf.revenue, 0) as revenue
    , COALESCE(mt.revenue_native, 0) + COALESCE(mf.revenue_native, 0) as revenue_native
FROM maple_treasury_revenue mt
FULL JOIN maple_fees mf
    ON mt.date = mf.date AND mt.token = mf.token AND mt.pool_name = mf.pool_name