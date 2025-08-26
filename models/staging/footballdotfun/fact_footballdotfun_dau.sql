{{config(
    materialized = 'table',
    snowflake_warehouse = 'FOOTBALLDOTFUN'
)}}

WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM landing_database.prod_landing.footballdotfun_dau
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:date::string, ' ', 1)) AS date,
        f.value:distinct_buyers::NUMBER AS dau
    FROM landing_database.prod_landing.footballdotfun_dau t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    f.date,
    f.dau
FROM flattened_json f