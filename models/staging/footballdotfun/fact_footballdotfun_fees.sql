{{config(
    materialized = 'table',
    snowflake_warehouse = 'FOOTBALLDOTFUN'
)}}


WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM landing_database.prod_landing.footballdotfun_fees
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:day::string, ' ', 1)) AS date,
        f.value:fees::NUMBER AS fees
    FROM landing_database.prod_landing.footballdotfun_fees t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    f.date,
    f.fees
FROM flattened_json f