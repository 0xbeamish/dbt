{{
    config(
        materialized="table",
        snowflake_warehouse="PENDLE"
    )
}}

SELECT
    a.value:chain::string as chain
    , a.value:name::string as name
    , a.value:decimals::number as decimals
    , a.value:symbol::string as symbol
    , lower(a.value:pt_address::string) as pt_address
    , lower(a.value:sy_address::string) as sy_address
FROM {{ source('PROD_LANDING', 'raw_pendle_pt_metadata') }},
lateral flatten(input => parse_json(source_json)) a
-- WHERE extraction_date = (SELECT max(extraction_date) FROM landing_database.prod_landing.raw_pendle_pt_metadata );
WHERE a.value:pt_address::string is not null and a.value:decimals::number is not null
QUALIFY ROW_NUMBER() OVER (PARTITION BY chain, pt_address ORDER BY extraction_date DESC) = 1