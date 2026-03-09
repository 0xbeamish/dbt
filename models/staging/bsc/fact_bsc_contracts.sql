{{ config(materialized="incremental", snowflake_warehouse="BSC", unique_key="date") }}

select
    'bsc' as chain,
    date_trunc(week, block_timestamp) as date,
    count(distinct from_address) as contract_deployers,
    count(*) as contracts_deployed
from {{ source('BSC_FLIPSIDE', 'fact_transactions') }}
where
    to_address is null
    {% if is_incremental() %}
        and block_timestamp >= (select max(date) from {{ this }})
    {% endif %}
group by date
order by date desc
