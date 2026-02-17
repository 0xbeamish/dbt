{{ config(materialized="table", enabled=false) }}
select
    block_timestamp::date as date,
    count(distinct tx_from) as daa,
    count(*) as txns,
    'axelar' as chain
from {{ source('AXELAR_FLIPSIDE_OSS', 'fact_transactions') }}
where block_timestamp is not null
group by date
