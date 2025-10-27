{{ config(snowflake_warehouse="SEI_LG", materialized="incremental", unique_key=["transaction_hash", "message_index", "wasm_event_index"]) }}
WITH base_atts AS (

    SELECT
        block_number,
        block_timestamp,
        transaction_hash,
        message_index,
        event_index,
        attribute_index,
        event_type,
        attribute_key,
        attribute_value
    FROM {{ref('fact_sei_message_events')}}
    WHERE event_type IN ('transfer')

    {% if is_incremental() %}
        AND block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)
, all_transfers as (
select
    block_number,
    block_timestamp,
    transaction_hash,
    message_index,
    event_index,
    event_type,
    OBJECT_AGG(
        attribute_key :: STRING,
        attribute_value :: variant
    ) AS j,
    j :sender :: STRING AS from_address,
    j :recipient :: STRING AS to_address,
    j :amount :: STRING AS amount
from base_atts
WHERE event_type = 'transfer'
group by 
    block_number
    , block_timestamp
    , transaction_hash
    , message_index
    , event_index
    , event_type
)
select
    block_number
    , block_timestamp
    , transaction_hash
    , message_index
    , event_index as wasm_event_index
    , row_number() over (partition by transaction_hash order by message_index, event_index) as event_index
    , event_type
    , from_address
    , to_address
    , SPLIT_PART(TRIM(REGEXP_REPLACE(amount, '[^[:digit:]]', ' ')), ' ', 0) AS amount_raw
    , RIGHT(amount, LENGTH(amount) - LENGTH(SPLIT_PART(TRIM(REGEXP_REPLACE(amount, '[^[:digit:]]', ' ')), ' ', 0))) AS contract_address
from all_transfers