{{ config(
    materialized="table",
    snowflake_warehouse="MEDIUM",
    schema="core",
    alias="ez_metrics",
    database="tulip"
) }}

WITH tvl_data AS (
    SELECT
        date,
        SUM(balance) as tvl
    FROM {{ ref('fact_tulip_tvl') }}
    GROUP BY date
)

SELECT
    date,
    'tulip' as artemis_id,
    tvl
FROM tvl_data
WHERE date < TO_DATE(SYSDATE())
ORDER BY date
