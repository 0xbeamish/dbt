{{ config(materialized="incremental", snowflake_warehouse="ANALYTICS_XL", unique_key=["transaction_hash", "event_index"]) }}

with
base as (
    {{ clean_goldsky_events_v2('hyperevm') }}
)
, backfill as (
    {{ clean_goldsky_events_v2('hyperevm_backfill') }}
)
, filtered_backfill as (
    select 
        block_number
        , block_timestamp
        , transaction_hash
        , transaction_index
        , event_index
        , contract_address
        , topic_zero
        , topics
        , topic_data
        , data
    from backfill
    where transaction_hash not in (
        '0x0e9a896f0d466f2080c84a37242160ab09fb84677f6b42237bffc693109324c1'
    )
)
, combined as (
    select 
        block_number
        , block_timestamp
        , transaction_hash
        , transaction_index
        , event_index
        , contract_address
        , topic_zero
        , topics
        , topic_data
        , data
    from base
    where transaction_hash not in (select transaction_hash from filtered_backfill)
    union all
    select 
        block_number
        , block_timestamp
        , transaction_hash
        , transaction_index
        , event_index
        , contract_address
        , topic_zero
        , topics
        , topic_data
        , data
    from filtered_backfill
)
select *
from combined
qualify row_number() over (partition by transaction_hash, event_index order by block_timestamp desc) = 1