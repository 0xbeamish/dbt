{{ config(materialized="view", enabled=false) }}
select
    date_trunc('day', block_timestamp) as date,
    count(distinct authorizers) as daa,
    count(distinct tx_id) as txns,
    'flow' as chain
from {{ source('FLOW_FLIPSIDE_OSS', 'fact_transactions') }}
where tx_succeeded = TRUE and date is not null
group by date

