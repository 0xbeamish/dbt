{{
    config(
        materialized="table",
        snowflake_warehouse="BLACKHOLE",
    )
}}

WITH max_date AS (
    SELECT
        MAX(extraction_date) AS extraction_date
    FROM {{ source('PROD_LANDING', 'raw_blackhole_transactions') }}
),

flattened_json AS (
    SELECT
        DATE(d.value:"block_date"::TIMESTAMP) AS date,
        d.value:"Transactions"::NUMBER AS transactions
    FROM {{ source('PROD_LANDING', 'raw_blackhole_transactions') }} t,
         LATERAL FLATTEN(input => TRY_PARSE_JSON(t.SOURCE_JSON)) d
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)

SELECT
    date,
    SUM(transactions) AS transactions
FROM flattened_json
GROUP BY date
ORDER BY date

