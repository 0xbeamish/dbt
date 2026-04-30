{{
    config(
        materialized="table",
        snowflake_warehouse='BITGET',
    )
}}

-- ============================================================================
-- Bitget Card NFT Mints
-- ============================================================================
-- Identifies wallets that minted the Bitget Card NFT on Arbitrum.
--
-- Contract: 0x133CAEecA096cA54889db71956c7f75862Ead7A0 (Bitget Card NFT)
-- Method:   Transfer events from the zero address indicate a mint.
--
-- This model was originally derived from a Dune Analytics query that used a
-- two-step approach: joining Approval events on a payment contract
-- (0x22043fDdF353308B4F2e7dA2e5284E4D087449e1) with Transfer events on the
-- NFT contract. We simplified this to a single query using ez_decoded_event_logs,
-- filtering for Transfer events from the zero address (standard ERC721 mint).
--
-- Materialized as table (not incremental) since this is a slowly-growing
-- lookup of card holders (~330k rows) and has no date column for lookback.
-- WARNING: Full table scan of ez_decoded_event_logs on every run (~7 min on
-- SMALL as of Mar 2026). If row count grows significantly, consider adding a
-- mint_date column and switching to incremental, or increasing warehouse size.
-- ============================================================================
select distinct
    tx_hash,
    decoded_log:to::string as wallet_address
from {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
where
    block_timestamp::date >= '2024-10-01'
    and contract_address = lower('0x133CAEecA096cA54889db71956c7f75862Ead7A0')
    and event_name = 'Transfer'
    and decoded_log:from::string = '0x0000000000000000000000000000000000000000'
    and tx_succeeded
