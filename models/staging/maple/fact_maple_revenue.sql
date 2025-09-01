{{
    config(
        materialized='table',
        snowflake_warehouse='MAPLE',
    )
}}

SELECT
    date(to_timestamp_ntz(timestamp - 83699)) as date,
    'USD' as token,
    'OTC' as pool_name,
    SUM(otc_revenue) as revenue,
    SUM(otc_revenue) as revenue_native
FROM
    {{ ref('fact_maple_otc_by_day') }} d
GROUP BY 1, 2, 3

UNION ALL

SELECT
    date,
    token,
    pool_name,
    SUM(revenue) as revenue,
    SUM(revenue_native) as revenue_native
FROM
    {{ ref('fact_maple_onchain_revenue') }}
GROUP BY 1, 2, 3
