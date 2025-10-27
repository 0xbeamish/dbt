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
            'write_acknowledgement',
            'packet_data'
        )

    {% if is_incremental() %}
        AND block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)
SELECT
    block_number,
    block_timestamp,
    transaction_hash,
    message_index,
    event_index,
    OBJECT_AGG(
        attribute_key :: STRING,
        TRY_PARSE_JSON(
            attribute_value
        ) :: variant
    ) AS j,
    j :packet_data :amount :: INT amount,
    j :packet_data :denom :: STRING denom,
    j :packet_data :receiver :: STRING receiver,
    j :packet_data :sender :: STRING sender
FROM base_atts
WHERE event_type = 'write_acknowledgement'
    AND attribute_key = 'packet_data'
GROUP BY
    block_number,
    block_timestamp,
    transaction_hash,
    event_index,
    message_index
