{{
    config(
        materialized="table",
        snowflake_warehouse="LIGHTER",
    )
}}

WITH latest AS (
    SELECT SOURCE_JSON
    FROM {{ source("PROD_LANDING", "raw_lighter_revenue") }}
    ORDER BY EXTRACTION_DATE DESC
    LIMIT 1
)
SELECT 
    f.value:bucket::DATE AS date,
    f.value:revenue_24h_usd::FLOAT AS revenue_24h_usd,
    f.value:maker_marketshare::FLOAT AS maker_marketshare,
    f.value:taker_marketshare::FLOAT AS taker_marketshare
FROM latest,
    LATERAL FLATTEN(input => PARSE_JSON(SOURCE_JSON):series) f