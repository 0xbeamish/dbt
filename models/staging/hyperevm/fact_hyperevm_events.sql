{{ config(materialized="incremental", snowflake_warehouse="HYPEREVM", unique_key=["transaction_hash", "event_index"]) }}

with
base as (
    {{ clean_goldsky_events_v2('hyperevm') }}
)
, backfill as (
    {{ clean_goldsky_events_v2('hyperevm_backfill') }}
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
    from backfill
)
select *
from combined
qualify row_number() over (partition by transaction_hash, event_index order by block_timestamp desc) = 1