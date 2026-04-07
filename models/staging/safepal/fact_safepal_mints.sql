{{
    config(
        materialized="incremental",
        snowflake_warehouse="SAFEPAL",
        incremental_strategy="merge",
        unique_key=["tx_hash", "wallet_address"],
    )
}}

-- ============================================================================
-- SafePal Card NFT Mints
-- ============================================================================
-- Identifies wallets that minted the SafePal Card NFT on Arbitrum.
-- Both SafePal and Bitget use the same Fiat24 infrastructure:
--   NFT contract: 0x133CAEecA096cA54889db71956c7f75862Ead7A0
--   Settlement:   0xe2e3B88B9893e18D0867c08f9cA93f8aB5935b14
--
-- To distinguish SafePal mints from other Fiat24 card mints (e.g. Bitget),
-- we join NFT Transfer events with Approval events from the SafePal anchor
-- contract (0x22043f...) in the same transaction. The anchor contract emits
-- an Approval where owner = 0xc2005d... (SafePal operator) during the mint flow.
-- ============================================================================
with anchor_approvals as (
    -- Find Approval events from the SafePal anchor contract
    select distinct tx_hash
    from {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    where
        contract_address = lower('0x22043fDdF353308B4F2e7dA2e5284E4D087449e1')
        and event_name = 'Approval'
        and decoded_log:owner::string = lower('0xc2005d5ae1fe27a481674fe7a12a012dfe35ee04')
        and tx_succeeded
        {% if is_incremental() %}
            and block_timestamp::date >= (select dateadd('day', -3, max(mint_date)) from {{ this }})
        {% endif %}
)

select distinct
    t.tx_hash,
    t.decoded_log:to::string as wallet_address,
    t.block_timestamp::date as mint_date
from {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }} t
inner join anchor_approvals a on t.tx_hash = a.tx_hash
where
    t.contract_address = lower('0x133CAEecA096cA54889db71956c7f75862Ead7A0')
    and t.event_name = 'Transfer'
    and t.decoded_log:from::string = '0x0000000000000000000000000000000000000000'
    and t.tx_succeeded
    {% if is_incremental() %}
        and t.block_timestamp::date >= (select dateadd('day', -3, max(mint_date)) from {{ this }})
    {% endif %}
