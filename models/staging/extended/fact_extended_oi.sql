{{
    config(
        materialized="table",
        snowflake_warehouse="EXTENDED",
    )
}}

WITH max_date AS (
    SELECT
        MAX(extraction_date) AS extraction_date
    FROM {{ source("PROD_LANDING", "raw_extended_open_interest") }}
),

flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(oi.value:"date"::string) AS date,
        oi.value:"market"::STRING AS market,
        oi.value:"open_interest_usd"::NUMBER AS open_interest_usd,
        oi.value:"open_interest_base"::NUMBER AS open_interest_base,
        TO_TIMESTAMP(oi.value:"timestamp"::NUMBER / 1000) AS ts
    FROM {{ source("PROD_LANDING", "raw_extended_open_interest") }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON):open_interest) oi
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)

SELECT
    date,
    market,
    MAX(open_interest_usd) AS open_interest_usd,
    MAX(open_interest_base) AS open_interest_base
FROM flattened_json
GROUP BY 1, 2
ORDER BY 1, 2