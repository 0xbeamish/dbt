{{ config(
    materialized="incremental", 
    snowflake_warehouse="HYPEREVM", 
    unique_key=["transaction_hash", "event_index"],
    tags=["realtime"],
    incremental_predicates = [
        "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -3, sysdate())"
    ]
) }}

with
base as (
    {{ clean_goldsky_events_v2('hyperevm', realtime=True) }}
)
, backfill as (
    {{ clean_goldsky_events_v2('hyperevm_backfill', realtime=True) }}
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
        '0x0e9a896f0d466f2080c84a37242160ab09fb84677f6b42237bffc693109324c1',
        '0x52c08720d2812d2e43c93a6783b8799b5c7520cd84b7929b23a3afdc5af3de1d'
    )
)
, missing_events as (
    select 
        source_json:"block_number"::integer as block_number
        , source_json:"block_timestamp"::timestamp as block_timestamp
        , '0x' || source_json:"transaction_hash"::string as transaction_hash
        , source_json:"transaction_index"::integer as transaction_index
        , source_json:"event_index"::integer as event_index
        , lower(source_json:"contract_address"::string) as contract_address
        , source_json:"topic_zero"::string as topic_zero
        , source_json:"topics"::array as topics
        , coalesce(source_json:"topic_data"::string, '') as topic_data
        , source_json:"data"::string as data
    from {{source("PROD_LANDING", "missing_hyperevm_logs")}}
    qualify row_number() over (partition by transaction_hash, event_index order by extraction_date desc) = 1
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
    from missing_events
    where transaction_hash not in (select transaction_hash from filtered_backfill)
        and transaction_hash not in (select transaction_hash from base)
)
select *
from combined
qualify row_number() over (partition by transaction_hash, event_index order by block_timestamp desc) = 1