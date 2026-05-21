{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

-- Liquidation Revenues
SELECT
    ts,
    hash,
    31210 AS code,
    value AS value
FROM {{ ref('fact_liquidation_revenue') }}

UNION ALL

SELECT
    ts,
    hash,
    21120 AS code,
    -value AS value
FROM {{ ref('fact_liquidation_revenue') }}

UNION ALL

-- Liquidation Expenses
SELECT
    block_timestamp as ts,
    transaction_hash as hash,
    31620 AS code,
    -value AS value
FROM {{ ref('fact_liquidation_expenses') }}

UNION ALL

SELECT
    block_timestamp as ts,
    transaction_hash as hash,
    21120 AS code,
    value AS value
FROM {{ ref('fact_liquidation_expenses') }}