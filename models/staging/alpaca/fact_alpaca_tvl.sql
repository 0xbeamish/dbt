{{
    config(
        materialized="table",
        snowflake_warehouse="X_SMALL",

    )
}}

/*
    Alpaca Finance TVL by Chain and Date

    Parses raw TVL data from DefiLlama API landing table.
    Provides daily TVL metrics at the chain level.

    Source: LANDING_DATABASE.PROD_LANDING.RAW_ALPACA_TVL
    Data Provider: DefiLlama API
*/

WITH raw_data AS (
    SELECT
        "date" AS raw_date,
        "chain" AS chain,
        "tvl" AS tvl,
        "protocol" AS protocol,
        "extracted_at" AS raw_extracted_at,
        "source" AS source
    FROM {{ source('PROD_LANDING', 'raw_alpaca_tvl') }}
    WHERE "tvl" IS NOT NULL
      AND "tvl" > 0
      AND "date" IS NOT NULL
)

SELECT
    TO_DATE(TO_TIMESTAMP_NTZ(raw_date / 1000000000)) AS date,
    chain,
    tvl,
    'alpaca-finance' AS protocol,
    TO_TIMESTAMP_NTZ(raw_extracted_at / 1000000000) AS extracted_at,
    source
FROM raw_data
ORDER BY date DESC, chain
