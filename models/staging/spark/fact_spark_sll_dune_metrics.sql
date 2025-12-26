{{config(
    materialized = 'table',
    snowflake_warehouse = 'SPARK'
)}}

WITH sll_revenue AS (
    SELECT
        date,
        revenue -- Significant revenue amount, sometimes negative
    FROM {{ ref('fact_spark_liquidity_layer_revenue') }}
),
sll_fees AS (
    SELECT
        date,
        fees -- Significant Fee amount
    FROM {{ ref('fact_spark_liquidity_layer_fees') }}
),
all_dates AS (
    SELECT date FROM sll_revenue
    UNION
    SELECT date FROM sll_fees
)
SELECT 
    all_dates.date,
    COALESCE(sll_revenue.revenue, 0) AS revenue,
    COALESCE(sll_fees.fees, 0) AS fees
FROM all_dates
LEFT JOIN sll_revenue USING (date)
LEFT JOIN sll_fees USING (date)
