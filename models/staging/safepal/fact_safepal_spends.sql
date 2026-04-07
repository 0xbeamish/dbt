{{
    config(
        materialized="incremental",
        snowflake_warehouse="SAFEPAL",
        incremental_strategy="merge",
        unique_key=["tx_hash", "event_index"],
    )
}}

-- ============================================================================
-- SafePal Card Spend Events
-- ============================================================================
-- Captures individual card spend (authorization) events from the Fiat24
-- settlement contract on Arbitrum. Same contract and event as Bitget Card.
--
-- Contract: 0xe2e3B88B9893e18D0867c08f9cA93f8aB5935b14 (Fiat24 settlement)
-- Event:    'Authorized' — emitted when a card transaction is authorized.
--
-- Currency contracts and FX rates (from SafePal Dune query, as of ~2024-12):
--   0xbe00f3db...  = USD  (1.0)
--   0x2c5d06f5...  = EUR  (1.1722)
--   0xd41f1f0c...  = CHF  (1.2514)
--   0x7288ac74...  = CNY  (0.1395)
--
-- NOTE: FX rates are static snapshots from the Dune query. paidAmount is in
-- cents (divided by 100). The Dune query also applies a UTC+8 timezone shift
-- which we omit (our standard is UTC).
-- TODO: Consider replacing static FX rates with a live rates dimension table
-- if drift becomes material.
-- ============================================================================
select
    tx_hash,
    event_index,
    block_timestamp::date as date,
    decoded_log:sender::string as wallet_address,
    decoded_log:cardCurrency::string as currency_contract,
    decoded_log:paidAmount::number / 100.0 as spend_amount,
    case
        when decoded_log:cardCurrency::string = lower('0x2c5d06f591d0d8cd43ac232c2b654475a142c7da')
            then decoded_log:paidAmount::number / 100.0 * 1.1722  -- EUR → USD
        when decoded_log:cardCurrency::string = lower('0xbe00f3db78688d9704bcb4e0a827aea3a9cc0d62')
            then decoded_log:paidAmount::number / 100.0            -- USD (no conversion)
        when decoded_log:cardCurrency::string = lower('0xd41f1f0cf89fd239ca4c1f8e8ada46345c86b0a4')
            then decoded_log:paidAmount::number / 100.0 * 1.2514  -- CHF → USD
        when decoded_log:cardCurrency::string = lower('0x7288ac74d211735374a23707d1518dcbbc0144fd')
            then decoded_log:paidAmount::number / 100.0 * 0.1395  -- CNY → USD
    end as transfer_volume
from {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
where
    block_timestamp::date >= '2024-10-01'
    and contract_address = lower('0xe2e3B88B9893e18D0867c08f9cA93f8aB5935b14')
    and event_name = 'Authorized'
    and tx_succeeded
    {% if is_incremental() %}
        and block_timestamp::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
