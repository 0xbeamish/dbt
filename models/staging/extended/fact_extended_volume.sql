{{
    config(
        materialized="table",
        snowflake_warehouse="EXTENDED",
    )
}}

WITH max_date AS (
    SELECT
        MAX(extraction_date) AS extraction_date
    FROM {{ source('PROD_LANDING', 'raw_extended_volume') }}
),

flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(c.value:"date"::string) AS date,
        c.value:"market"::STRING AS market,
        c.value:"volume"::NUMBER AS volume,
        c.value:"open"::FLOAT AS open,
        c.value:"high"::FLOAT AS high,
        c.value:"low"::FLOAT AS low,
        c.value:"close"::FLOAT AS close,
        TO_TIMESTAMP(c.value:"timestamp"::NUMBER / 1000) AS ts
    FROM {{ source('PROD_LANDING', 'raw_extended_volume') }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON):candles) c
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)

SELECT
    date,
    market,
    SUM(volume) AS volume,
    MAX(open) AS open,
    MAX(high) AS high,
    MAX(low) AS low,
    MAX(close) AS close
FROM flattened_json
GROUP BY 1, 2
ORDER BY 1, 2