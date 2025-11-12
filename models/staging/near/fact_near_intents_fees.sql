{{
    config(
        materialized="table",
        snowflake_warehouse="NEAR",
    )
}}

with
    max_extraction as (
        select max(extraction_date) as max_date
        from {{ source("PROD_LANDING", "raw_near_intent_fees") }}
        
    ),
    latest_data as (
        select parse_json(source_json) as data
        from {{ source("PROD_LANDING", "raw_near_intent_fees") }}
        where extraction_date = (select max_date from max_extraction)
    )
select
    left(f.value:date_at::string, 10)::date as date
    , f.value:fee::number as fee_usd
    , f.value:referral::string as referral
    , 'near' as chain
from latest_data, lateral flatten(input => data) f
