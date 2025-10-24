{{ config(snowflake_warehouse="BALANCES_XL", materialized="incremental", unique_key=["transaction_hash", "message_index", "event_index"]) }}

WITH base_atts AS (
    SELECT
        block_number,
        block_timestamp,
        transaction_hash,
        message_index,
        event_index,
        event_type,
        attribute_key,
        attribute_value
    from {{ref('fact_sei_message_events')}}
    WHERE
        event_type IN (
            'send_packet',
            'acknowledge_packet',
            'timeout_packet'
        )
        AND attribute_key IN (
            'packet_sequence',
            'packet_src_channel',
            'packet_dst_channel'
        )
    {% if is_incremental() %}
        AND block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)
, all_data as (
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
        ) AS j
    from base_atts
    group by 
        block_number
        , block_timestamp
        , transaction_hash
        , message_index
        , event_index
        , event_type
)
SELECT
    block_number,
    block_timestamp,
    transaction_hash,
    message_index,
    event_index,
    event_type,
    j :packet_sequence :: STRING AS packet_sequence,
    j :packet_src_channel :: STRING AS packet_src_channel,
    j :packet_dst_channel :: STRING AS packet_dst_channel
FROM all_data