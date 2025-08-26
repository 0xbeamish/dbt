{{config(
    materialized = 'table',
    snowflake_warehouse = 'FOOTBALLDOTFUN'
)}}


WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM landing_database.prod_landing.footballdotfun_volume
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:day::string, ' ', 1)) AS date,
        f.value:buy_usd::NUMBER AS buy_usd,
        f.value:sell_usd::NUMBER AS sell_usd
    FROM landing_database.prod_landing.footballdotfun_volume t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    f.date,
    f.sell_usd,
    f.buy_usd
FROM flattened_json f