{{ config(materialized="view", snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL')) }}

select
    block_number
    , block_timestamp
    , transaction_hash
    , transaction_index
    , event_index
    , contract_address
    , topics
    , topic_0 as topic_zero
    , topic_1
    , topic_2
    , topic_3
    , data
    , event_removed
    , origin_function_signature
    , tx_succeeded
    , topic_data
    , tx_from_address
    , tx_to_address
from {{ source("GOLD_TEMPO", "FACT_EVENTS") }}
