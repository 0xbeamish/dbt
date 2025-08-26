{{
    config(
        materialized='table',
        snowflake_warehouse='TOTAL',
    )
}}

SELECT
    a.value:timestamp::date as date
    , a.value:totalYbsMcapUsd::number as total_ybs_supply
FROM {{ source('PROD_LANDING', 'raw_yield_bearing_stablecoin_total_mc') }},
LATERAL FLATTEN (input => parse_json(source_json)) a
WHERE extraction_date = (SELECT MAX(extraction_date) FROM {{ source('PROD_LANDING', 'raw_yield_bearing_stablecoin_total_mc') }})
