{{
    config(
        materialized="table",
        snowflake_warehouse="BSC",
    )
}}


WITH
flattened_json AS (
    SELECT
        t.extraction_date as date,
        f.value:exchange::STRING as exchange,
        f.value:symbol::STRING as symbol,
        f.value:rate::FLOAT AS funding_rate
    FROM {{ source("PROD_LANDING", "raw_lighter_funding_rates") }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
)
SELECT
    date::date as date,
    exchange,
    symbol,
    AVG(funding_rate) AS funding_rate
FROM flattened_json
WHERE exchange = 'binance'
GROUP BY 1,2,3