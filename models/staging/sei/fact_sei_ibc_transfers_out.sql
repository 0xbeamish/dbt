{{ config(snowflake_warehouse="SEI_LG", materialized="incremental", unique_key=["transaction_hash", "message_index", "event_index"]) }}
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
    WHERE
        event_type IN (
            'ibc_transfer'
        )

    {% if is_incremental() %}
        AND block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)
, all_packets AS (
    SELECT
        transaction_hash,
        block_timestamp,
        message_index,
        event_type,
        packet_sequence,
        packet_src_channel,
        packet_dst_channel
    FROM {{ ref('fact_sei_ibc_transfer_packets') }}
    {% if is_incremental() %}
        WHERE block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)
, ack_pack AS (
    SELECT
        packet_sequence,
        packet_src_channel,
        packet_dst_channel
    FROM all_packets
    WHERE event_type = 'acknowledge_packet' 
    qualify ROW_NUMBER() over ( PARTITION BY packet_sequence, packet_src_channel, packet_dst_channel ORDER BY block_timestamp) = 1
)
, successful_sends as (
    SELECT
        all_packets.transaction_hash,
        all_packets.message_index
    FROM all_packets 
    JOIN ack_pack ON all_packets.packet_sequence = ack_pack.packet_sequence
        AND all_packets.packet_src_channel = ack_pack.packet_src_channel
        AND all_packets.packet_dst_channel = ack_pack.packet_dst_channel
    WHERE all_packets.event_type = 'send_packet'
)
SELECT
    A.block_number,
    A.block_timestamp,
    A.transaction_hash,
    A.message_index,
    A.event_index,
    OBJECT_AGG(
        A.attribute_key :: STRING,
        A.attribute_value :: variant
    ) AS j,
    j :sender :: STRING AS sender,
    j :receiver :: STRING AS receiver
FROM base_atts A
JOIN successful_sends b
    ON A.transaction_hash = b.transaction_hash
    AND A.message_index = b.message_index
WHERE A.event_type = 'ibc_transfer'
GROUP BY
    A.block_number,
    A.block_timestamp,
    A.transaction_hash,
    A.message_index,
    A.event_index