{{
    config(
        materialized="table",
        snowflake_warehouse="DRIFT",
    )
}}


WITH max_date AS (
    SELECT MAX(extraction_date) AS extraction_date
    FROM LANDING_DATABASE.PROD_LANDING.raw_drift_funding_rates
),
flattened_json AS (
    SELECT
        t.extraction_date::date                                 AS date,
        'drift'                                                 AS exchange,
        f.value:base_currency::string                               AS symbol,
        f.value:product_type::string                            AS product_type,
        f.value:funding_rate::float                             AS funding_rate,
        f.value:open_interest::float                            AS open_interest
    FROM LANDING_DATABASE.PROD_LANDING.raw_drift_funding_rates t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
      AND COALESCE(f.value:product_type::string, 'PERP') = 'PERP'
)
SELECT
    date,
    exchange,
    symbol,
    AVG(funding_rate)        AS funding_rate,
    AVG(open_interest)       AS open_interest
FROM flattened_json
GROUP BY 1,2,3
ORDER BY 1 DESC, 2, 3