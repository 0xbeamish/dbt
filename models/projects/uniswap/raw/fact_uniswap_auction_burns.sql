{{
    config(
        materialized="incremental"
        , snowflake_warehouse='ANALYTICS_XL'
        , unique_key=['transaction_hash', 'event_index']
    )
}}

SELECT
    block_timestamp,
    transaction_hash,
    event_index,
    amount_native,
    amount
FROM
    {{ ref('fact_ethereum_token_transfers') }}
WHERE
    TRUE
    AND lower(contract_address) = lower('0x1f9840a85d5af5bf1d1762f925bdaddc4201f984')
    AND lower(to_address) = lower('0x000000000000000000000000000000000000dEaD')
    AND transaction_hash in (
        SELECT
            transaction_hash
        FROM
            {{ ref('fact_ethereum_events') }}
        WHERE
            TRUE
            AND lower(contract_address) = lower('0x0D5Cd355e2aBEB8fb1552F56c965B867346d6721') -- Firepit contract, emits 'Released' event on token burns
            AND block_timestamp::date > '2025-12-26' -- roughly the start of the auctions, add a day for safety buffer
            AND topic_zero = '0x0143172ff1dd87f3691e870b3fb5616db820278d26d2d16c3e03330a240a6c38' -- Released event
            {% if is_incremental() %}
                AND block_timestamp > (select max(block_timestamp) from {{ this }})
            {% endif %}
    )
    {% if is_incremental() %}
        AND block_timestamp > (select max(block_timestamp) from {{ this }})
    {% endif %}