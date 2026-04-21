{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPEREVM",
        unique_key=["block_timestamp", "transaction_hash", "event_index"]
    )
}}

-- CCTP USDC burns (outbound transfers from Hyperliquid to other chains)
-- Mirrors fact_hyperevm_cctp_usdc_mints but captures transfers TO zero address
-- joined with MessageSent events on MessageTransmitterV2
WITH cctp_sent AS (
    SELECT
        block_timestamp
        , transaction_hash
        , destination_domain
    FROM {{ ref("fact_hyperevm_cctp_message_sent") }}
    {% if is_incremental() %}
        WHERE
            block_timestamp
            > (SELECT dateadd('day', -3, max(block_timestamp)) FROM {{ this }})
    {% endif %}
)

, usdc_transfers AS (
    SELECT
        block_number
        , block_timestamp
        , transaction_hash
        , event_index
        , from_address
        , to_address
        , contract_address AS token_address
        , amount_raw AS amount_native
        , amount_native AS amount_adjusted
        , amount AS amount_usd
        , price AS price_usd
        , 6 AS decimals
    FROM {{ ref("fact_hyperevm_token_transfers") }}
    WHERE
        -- native USDC
        lower(contract_address)
        = lower('0xb88339cb7199b77e23db6e890353e22632ba630f')
        -- burn
        AND lower(to_address)
        = lower('0x0000000000000000000000000000000000000000')
        {% if is_incremental() %}
            AND block_timestamp
            > (SELECT dateadd('day', -3, max(block_timestamp)) FROM {{ this }})
        {% endif %}
)

, cctp_domain_map AS (
    SELECT
        column1 AS domain_id
        , column2 AS chain_name
    FROM (
        VALUES
        (0, 'ethereum')
        , (1, 'avalanche')
        , (2, 'optimism')
        , (3, 'arbitrum')
        , (4, 'base')
        , (5, 'polygon')
        , (6, 'solana')
        , (7, 'noble')
    )
)

SELECT
    m.block_timestamp

    , null AS src_messaging_contract_address
    , null AS dst_messaging_contract_address
    , m.block_timestamp AS src_block_timestamp
    , null AS dst_block_timestamp

    , m.transaction_hash
    , m.transaction_hash AS src_transaction_hash
    , null AS dst_transaction_hash

    , m.event_index
    , m.event_index AS src_event_index
    , null AS dst_event_index

    , m.from_address AS depositor
    , null AS recipient

    , m.amount_native
    , m.amount_adjusted
    , null AS fee

    , m.token_address AS origin_token

    , null AS destination_token
    , m.token_address
    , 'hyperliquid' AS source_chain

    , m.price_usd
    , 'USDC' AS source_token_symbol
    , 'USDC' AS destination_token_symbol
    , m.decimals
    , 'cctp' AS rail
    , 'burn' AS direction
    , coalesce(m.amount_usd, m.amount_adjusted, 0) AS amount_usd
    , coalesce(dm.chain_name, 'unknown') AS destination_chain

FROM usdc_transfers AS m
LEFT JOIN cctp_sent AS s
    ON m.transaction_hash = s.transaction_hash
LEFT JOIN cctp_domain_map AS dm
    ON s.destination_domain = dm.domain_id
WHERE s.transaction_hash IS NOT null
