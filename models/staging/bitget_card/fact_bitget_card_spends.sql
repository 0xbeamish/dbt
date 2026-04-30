{{
    config(
        materialized="incremental",
        snowflake_warehouse='BITGET',
        incremental_strategy="merge",
        unique_key=["tx_hash", "event_index"],
    )
}}

-- ============================================================================
-- Bitget Card Spend Events
-- ============================================================================
-- Captures individual card spend (authorization) events from the Bitget Card
-- settlement contract on Arbitrum.
--
-- Contract: 0xe2e3B88B9893e18D0867c08f9cA93f8aB5935b14 (settlement contract)
-- Event:    'Authorized' — emitted when a card transaction is authorized.
--           'Reversed' events (refunds) are excluded.
--
-- The decoded_log contains:
--   - sender:             wallet address of the cardholder
--   - paidAmount:         spend amount in the card's local currency (in cents)
--   - cardCurrency:       contract address identifying the currency
--   - cardId / tokenId:   card identifier fields
--
-- Currency contracts and FX rates (hardcoded, sourced from original Dune query):
--   0xbe00f3db...  = USD  (1.0)
--   0x2c5d06f5...  = EUR  (1.1722)
--   0xd41f1f0c...  = CHF  (1.25)
--   0x7288ac74...  = CNY  (0.14)
--
-- NOTE: FX rates are static snapshots pinned to 2024-12-16 (from original Dune
-- query). These should be periodically reviewed — consider replacing with a
-- live rates dimension table if drift becomes material. If Bitget adds a new
-- cardCurrency contract, transfer_volume will be NULL for those rows, which
-- are filtered out downstream in fact_bitget_card_transfers. A test on the
-- TOKEN column (expect_column_values_to_be_in_set) will warn on unknowns.
--
-- Data verification (2026-03-25):
--   We verified that decoded_log:paidAmount matches the raw data field at
--   slot index 3 (hex position 193-256) by comparing both for the same tx.
--   The value 0x08fc = 2300 decimal = paidAmount of 2300, confirming the
--   decoded field is correct.
--
-- Volume comparison vs Dune reference query:
--   Our model produces ~1.9x the volume of the original Dune query. This is
--   because the Dune query uses a more restrictive mint-join pattern (Approval +
--   Transfer two-table join) that filters out more wallets. Our per-currency
--   breakdown and FX conversion math was verified against raw Flipside data
--   for Dec 2025: USD=4,676,844 + EUR=953,901 + CNY=1,250,866 + CHF=82,995 =
--   6,964,606 (unfiltered). After mint filter (~3.5% removal) = ~6.7M, matching
--   our agg output of 6,622,600.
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
            then decoded_log:paidAmount::number / 100.0 * 1.25    -- CHF → USD
        when decoded_log:cardCurrency::string = lower('0x7288ac74d211735374a23707d1518dcbbc0144fd')
            then decoded_log:paidAmount::number / 100.0 * 0.14    -- CNY → USD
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
