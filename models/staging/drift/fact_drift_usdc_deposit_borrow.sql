{{ config(materialized="table", snowflake_warehouse="DRIFT") }}

with
    max_extraction_date as (
        select max(extraction_date) as max_extraction_date
        from {{ source("PROD_LANDING", "raw_drift_usdc_deposit_borrow_data") }}
    )

select 
    value:borrows::float as borrows,
    value:deposits::float as deposits,
    value:tvl::float as tvl,
    value:timestamp::timestamp as timestamp,
    value:date::date as date
from {{ source("PROD_LANDING", "raw_drift_usdc_deposit_borrow_data") }}, 
lateral flatten(input => parse_json(source_json))
where extraction_date = (select max_extraction_date from max_extraction_date)