{{config(materialized='table', snowflake_warehouse='M0')}}
with mints as (
select 
    block_timestamp::timestamp::date as date
    , amount::float/1e6 as amount
    , principal_amount::float/1e6 as principal_amount
from {{source('dlt_landing', '_dlt_loads')}} loads 
inner join {{source('dlt_landing', 'm0_supply')}} supply on loads.load_id = _dlt_load_id
inner join {{source('dlt_landing', 'm0_supply__mint_executeds')}} mint_executeds on supply._dlt_id = mint_executeds._dlt_parent_id
qualify row_number() over(partition by block_timestamp::timestamp::date order by inserted_at desc) = 1
)
select 
    date
    , sum(amount) as amount
    , sum(principal_amount) as principal_amount
from mints
group by date