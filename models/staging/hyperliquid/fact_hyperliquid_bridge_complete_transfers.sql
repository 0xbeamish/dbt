{{
    config(
        materialized="incremental",
        snowflake_warehouse="HYPERLIQUID",
        unique_key=["block_timestamp", "transaction_hash", "event_index"]
    )
}}

WITH
hyperliquid_transfers AS (
    SELECT
        block_number,
        block_timestamp,
        tx_hash,
        tx_position,
        event_index,
        from_address,
        to_address,
        contract_address,
        token_standard,
        token_is_verified,
        name,
        symbol,
        decimals,
        raw_amount_precise,
        raw_amount,
        amount_precise,
        amount,
        amount_usd,
        origin_function_signature,
        origin_from_address,
        origin_to_address,
        ez_token_transfers_id
    FROM {{ source('ARBITRUM_FLIPSIDE', 'ez_token_transfers') }}
    WHERE lower(contract_address) = lower('0xaf88d065e77c8cC2239327C5EDb3A432268e5831')
      AND (
          lower(from_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7')  -- withdrawals
          OR lower(to_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7')    -- deposits
      )
      {% if is_incremental() %}
        AND block_timestamp > (SELECT dateadd('day', -3, max(block_timestamp)) FROM {{ this }})
      {% endif %}
)

SELECT
    block_timestamp
    , IFF(lower(to_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), '0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7', null) as src_messaging_contract_address
    , IFF(lower(from_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), '0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7', null) as dst_messaging_contract_address
    , IFF(lower(to_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), block_timestamp, null) as src_block_timestamp  -- deposits have source timestamp
    , IFF(lower(from_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), block_timestamp, null) as dst_block_timestamp  -- withdrawals have destination timestamp
    , tx_hash as transaction_hash
    , IFF(lower(to_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), tx_hash, null) as src_transaction_hash  -- deposits
    , IFF(lower(from_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), tx_hash, null) as dst_transaction_hash  -- withdrawals
    , event_index
    , IFF(lower(to_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), event_index, null) as src_event_index  -- deposits
    , IFF(lower(from_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), event_index, null) as dst_event_index  -- withdrawals
    , IFF(lower(to_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), from_address, to_address) as depositor  -- for deposits: external user, for withdrawals: bridge contract
    , IFF(lower(to_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), from_address, origin_from_address) as recipient   -- for deposits: bridge contract, for withdrawals: external user
    , raw_amount as amount_native
    , amount_precise as amount_adjusted
    , coalesce(amount_usd, amount_precise * 1, 0) as amount_usd
    , null as fee  -- No fee information available in token transfers
    , IFF(lower(to_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), contract_address, null) as origin_token
    , IFF(lower(from_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), contract_address, null) as destination_token
    , contract_address as token_address
    , IFF(lower(to_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), 'arbitrum', 'hyperliquid') as source_chain  -- deposits come from arbitrum
    , IFF(lower(to_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'),  'hyperliquid', 'arbitrum') as destination_chain  -- withdrawals go to arbitrum
    , coalesce(amount_usd / nullif(amount_precise, 0), 1) as price_usd
    , symbol as source_token_symbol
    , symbol as destination_token_symbol
    , decimals
    , 'bridge2' as rail
    , IFF(lower(to_address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7'), 'deposit', 'withdraw') as direction
FROM hyperliquid_transfers
