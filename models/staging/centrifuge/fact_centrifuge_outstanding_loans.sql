{{
    config(
        materialized='table',
        snowflake_warehouse='CENTRIFUGE',
    )
}}

with
    max_extraction as (
        select max(extraction_date) as max_date
        from {{ source("PROD_LANDING", "raw_centrifuge_outstanding_loans") }}
    )
select
    value:time::date as date,
    value:pool::string as pool,
    value:outstanding_loans::float as oustanding_loans,
    value:total_outstanding_loans::float as total_outstanding_loans,
from
    {{ source("PROD_LANDING", "raw_centrifuge_outstanding_loans") }},
    lateral flatten(input => parse_json(source_json))
where extraction_date = (select max_date from max_extraction)
