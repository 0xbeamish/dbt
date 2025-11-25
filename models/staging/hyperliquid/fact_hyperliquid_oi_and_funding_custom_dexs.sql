{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
    )
}}


SELECT
  TO_DATE(t.extraction_date) AS date,
  f.value:"asset"::STRING AS symbol,
  f.value:"open_interest_usd"::FLOAT AS open_interest,
  f.value:"funding"::FLOAT AS funding_rate
FROM {{ source("PROD_LANDING", "raw_hyperliquid_oi_custom_dexes") }} t,
    LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
QUALIFY t.extraction_date = MAX(t.extraction_date)
    OVER (PARTITION BY TO_DATE(t.extraction_date))





