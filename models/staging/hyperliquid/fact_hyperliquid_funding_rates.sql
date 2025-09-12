{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
    )
}}


WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM LANDING_DATABASE.PROD_LANDING.raw_lighter_funding_rates
),
flattened_json AS (
    SELECT
        t.extraction_date as date,
        f.value:exchange::STRING as exchange,
        f.value:symbol::STRING as symbol,
        f.value:rate::FLOAT AS funding_rate
    FROM LANDING_DATABASE.PROD_LANDING.raw_lighter_funding_rates t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    date,
    exchange,
    symbol,
    AVG(funding_rate) AS funding_rate
FROM flattened_json
WHERE exchange = 'hyperliquid'
GROUP BY 1,2,3