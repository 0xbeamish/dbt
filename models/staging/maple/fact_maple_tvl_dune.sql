{{
    config(
        materialized="table",
        snowflake_warehouse="MAPLE",
    )
}}

with
    max_extraction as (
        select max(extraction_date) as max_date
        from {{ source("PROD_LANDING", "raw_maple_tvl_dune" ) }}
        
    ),
   latest_data as (
        select parse_json(source_json) as data
        from {{ source("PROD_LANDING", "raw_maple_tvl_dune") }}
        where extraction_date = (select max_date from max_extraction)
            and source_url = 'https://dune.com/queries/5603650'
    ),
    flattened_data as (
        select
            f.value:date::date as date,
            f.value:pool_name::string as pool_name,
            f.value:pool_id::string as pool_id,
            f.value:tvl::number as tvl,
            f.value:outstanding::number as outstanding
        from latest_data, lateral flatten(input => data) as f
    )
select 
    flat.date, 
    ca.pool_name, 
    ca.pool_id,
    ca.asset,
    flat.tvl, 
    flat.outstanding
from flattened_data flat
join {{ source('MANUAL_STATIC_TABLES', 'maple_contract_addresses') }} ca on LOWER(flat.pool_id) = LOWER(ca.pool_id)
where date < to_date(sysdate())
order by date desc