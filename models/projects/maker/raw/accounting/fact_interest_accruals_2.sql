{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT 
    *,
    SUM(dart) OVER (PARTITION BY ilk ORDER BY ts) AS cumulative_dart
FROM {{ ref('fact_interest_accruals_1') }}