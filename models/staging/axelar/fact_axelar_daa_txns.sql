{{ config(materialized="table") }}
select
    block_timestamp::date as date,
    count(distinct tx_from) as daa,
    count(*) as txns,
    'axelar' as chain
from {{ source('AXELAR_FLIPSIDE_OSS', 'fact_transactions') }}
group by date
