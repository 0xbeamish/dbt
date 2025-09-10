{{
    config(
        materialized="table",
        snowflake_warehouse="ONDO"
    )
}}

WITH latest_data AS (
    SELECT * 
    FROM {{ source("PROD_LANDING", "raw_ondo_gm_symbols") }}
    WHERE extraction_date = (SELECT MAX(extraction_date) FROM {{ source("PROD_LANDING", "raw_ondo_gm_symbols") }})
)

, with_symbols AS (
    SELECT 
        s.value:"symbol"::VARCHAR AS symbol
        , s.value:"addresses"::ARRAY AS addresses
        , ld.extraction_date
    FROM latest_data ld,
    LATERAL FLATTEN(input => ld.source_json) s
)

SELECT 
    ws.symbol
    , a.value:"address"::VARCHAR AS contract_address
    , a.value:"decimals"::INT AS decimals
    , a.value:"networkChainId"::VARCHAR AS chain_id
    , ws.extraction_date
FROM with_symbols ws,
LATERAL FLATTEN(input => addresses) a