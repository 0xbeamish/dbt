{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPEREVM",
        unique_key=["block_timestamp", "transaction_hash", "event_index"]
    )
}}

-- MessageSent events on HyperEVM MessageTransmitterV2
-- These correspond to outbound CCTP transfers (burns) from Hyperliquid
WITH ev AS (
    SELECT
        block_number
        , block_timestamp
        , transaction_hash
        , transaction_index
        , event_index
        , contract_address
        , decoded_log
    FROM {{ ref("fact_hyperevm_decoded_events") }}
    WHERE
        lower(contract_address)
        = lower('0x81D40F21F12A8F0E3252Bccb954D722d4c464B64')
        AND lower(event_name) = 'messagesent'
        {% if is_incremental() %}
            AND block_timestamp
            > (SELECT dateadd('day', -3, max(block_timestamp)) FROM {{ this }})
        {% endif %}
)

SELECT
    block_number
    , block_timestamp
    , transaction_hash
    , event_index
    , decoded_log:"message"::string AS message_bytes
    , decoded_log:"destinationDomain"::number AS destination_domain
    , 'hyperevm' AS chain
    , 'cctp' AS rail
FROM ev
