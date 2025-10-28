{{
    config(
        materialized="table"
        , snowflake_warehouse="SONIC"
    )   
}}

SELECT
    a.value:date::date as date,
    a.value:burnt_fee_share::number as burnt_fee_share_raw,
    a.value:burnt_fee_share::number / pow(10,18) as burnt_fee_share,
    a.value:treasury_fee_share::number as treasury_fee_share_raw,
    a.value:treasury_fee_share::number / pow(10, 18) as treasury_fee_share,
    extraction_date
FROM
    {{ source("PROD_LANDING", "raw_sonic_constants") }},
    lateral flatten (input => parse_json(source_json)) a
QUALIFY ROW_NUMBER() OVER (PARTITION BY a.value:date ORDER BY extraction_date DESC) = 1