{{config(
    materialized = 'table',
    snowflake_warehouse = 'SPARK'
)}}

WITH sparklend_revenue AS (
    SELECT
        date,
        revenue
    FROM {{ ref('fact_spark_sparklend_revenue') }}
),
sll_revenue AS (
    SELECT
        date,
        revenue
    FROM {{ ref('fact_spark_liquidity_layer_revenue') }}
),
sll_fees AS (
    SELECT
        date,
        fees
    FROM {{ ref('fact_spark_liquidity_layer_fees') }}
),
morpho_curator_fees AS (
    SELECT
        date,
        fees
    FROM {{ ref('fact_spark_morpho_curator_fees') }}
),
all_dates AS (
    SELECT date FROM sparklend_revenue
    UNION
    SELECT date FROM sll_revenue
    UNION
    SELECT date FROM sll_fees
    UNION
    SELECT date FROM morpho_curator_fees
)
SELECT 
    all_dates.date,
    COALESCE(sparklend_revenue.revenue, 0) + COALESCE(sll_revenue.revenue, 0) AS revenue,
    COALESCE(sll_fees.fees, 0) + COALESCE(morpho_curator_fees.fees, 0) AS fees
FROM all_dates
LEFT JOIN sparklend_revenue USING (date)
LEFT JOIN sll_revenue USING (date)
LEFT JOIN sll_fees USING (date)
LEFT JOIN morpho_curator_fees USING (date)
