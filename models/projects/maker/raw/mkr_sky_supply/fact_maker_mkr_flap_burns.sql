{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
    )
}}

with base as (
    SELECT 
        a.value:dt::date as date,
        a.value:burn_mkr_amount::number as mkr_burned,
        extraction_date
    FROM {{ source('PROD_LANDING', 'raw_maker_mkr_burns') }},
    lateral flatten (input => parse_json(source_json)) a
)
select 
    date,
    case when date > '2021-11-15' then coalesce(mkr_burned, 0) else 0 end as mkr_burned
from base
where true
qualify row_number() over (partition by date order by extraction_date asc) = 1