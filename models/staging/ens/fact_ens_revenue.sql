
-- ENS is set as X-SMALL, so running this on MEDIUM for now
{{ config(materialized="table", snowflake_warehouse="MEDIUM") }}

with name_registered_events_new as (
    select
        e.block_timestamp::date as date,
        e.block_timestamp,
        e.tx_hash,
        e.contract_address,
        e.event_name,
        e.decoded_log,
        e.decoded_log:baseCost::NUMBER / 1e18 as cost_native,
        e.decoded_log:expires::TIMESTAMP as expiration_date,
        e.decoded_log:label::STRING as label,
        e.decoded_log:name::STRING as name,
        e.decoded_log:owner::STRING as owner
    from {{ source("ETHEREUM_FLIPSIDE", "ez_decoded_event_logs") }} e
    where contract_address in (lower('0x253553366da8546fc250f225fe3d25d0c782303b'))
    and event_name = 'NameRegistered'
    and cost_native is not null --< 10
    
) 
, name_registered_events_old as (
    select
        e.block_timestamp::date as date,
        e.block_timestamp,
        e.tx_hash,
        e.contract_address,
        e.event_name,
        e.decoded_log,
        e.decoded_log:cost::NUMBER / 1e18 as cost_native,
        e.decoded_log:expires::TIMESTAMP as expiration_date,
        e.decoded_log:label::STRING as label,
        e.decoded_log:name::STRING as name,
        e.decoded_log:owner::STRING as owner
    from {{ source("ETHEREUM_FLIPSIDE", "ez_decoded_event_logs") }} e
    where contract_address in (lower('0x283af0b28c62c092c9727f1ee09c02ca627eb7f5'))
    and event_name = 'NameRegistered'
    and cost_native is not null --< 10
    and date < '2024-12-20'
    
) 

, name_renewed_events_new as (
    select
        e.block_timestamp::date as date,
        e.block_timestamp,
        e.tx_hash,
        e.contract_address,
        e.event_name,
        e.decoded_log,
        e.decoded_log:cost::NUMBER / 1e18 as cost_native,
        e.decoded_log:expires::TIMESTAMP as expiration_date,
        e.decoded_log:label::STRING as label,
        e.decoded_log:name::STRING as name,
        e.decoded_log:owner::STRING as owner
    from {{ source("ETHEREUM_FLIPSIDE", "ez_decoded_event_logs") }} e
    where contract_address in (lower('0x253553366da8546fc250f225fe3d25d0c782303b'))
    and event_name = 'NameRenewed' -- or event_name = 'NameRenewed')
    and cost_native is not null -- < 10     
    and date < '2024-12-20'
) 
, name_renewed_events_old as (
    select
        e.block_timestamp::date as date,
        e.block_timestamp,
        e.tx_hash,
        e.contract_address,
        e.event_name,
        e.decoded_log,
        e.decoded_log:cost::NUMBER / 1e18 as cost_native,
        e.decoded_log:expires::TIMESTAMP as expiration_date,
        e.decoded_log:label::STRING as label,
        e.decoded_log:name::STRING as name,
        e.decoded_log:owner::STRING as owner
    from {{ source("ETHEREUM_FLIPSIDE", "ez_decoded_event_logs") }} e
    where contract_address in (lower('0x283af0b28c62c092c9727f1ee09c02ca627eb7f5'))
    and event_name = 'NameRenewed' -- or event_name = 'NameRenewed')
    and cost_native is not null -- < 10 
) 
, aggregated_query as (    
    select
        date,
        sum(cost_native * p.price) as revenue
    from name_registered_events_new
    left join {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }} p
        on date_trunc('hour', block_timestamp) = p.hour and p.name = 'ethereum'
    group by date
    
    union all
    
    
    select
        date,
        sum(cost_native * p.price) as revenue
    from name_registered_events_old
    left join {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }} p
        on date_trunc('hour', block_timestamp) = p.hour and p.name = 'ethereum'
    group by date

    union all
    
    select
        date,
        sum(cost_native * p.price) as revenue
    from name_renewed_events_new
    left join {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }} p
        on date_trunc('hour', block_timestamp) = p.hour and p.name = 'ethereum'
    group by date

    union all 

    select
        date,
        sum(cost_native * p.price) as revenue
    from name_renewed_events_old
    left join {{ source("ETHEREUM_FLIPSIDE_PRICE", "ez_prices_hourly") }} p
        on date_trunc('hour', block_timestamp) = p.hour and p.name = 'ethereum'
    group by date
)
select
    date,
    sum(revenue) as revenue
from aggregated_query
where date > '2023-02-01'
group by date