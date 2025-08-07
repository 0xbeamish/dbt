{{config( materialized="table")}}

select to_date(value:createdAt) as date, value:defaultValue::float as total_staked_native
from {{ source("PROD_LANDING", "raw_ton_staking_data") }},
lateral flatten(input => source_json:data:assets[0]:metrics)
qualify row_number() over (partition by to_date(value:createdAt) order by extraction_date desc) = 1

