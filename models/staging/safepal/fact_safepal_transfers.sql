{{
    config(
        materialized="incremental",
        snowflake_warehouse="SAFEPAL",
        incremental_strategy="merge",
        unique_key=["tx_hash", "event_index"],
    )
}}

-- ============================================================================
-- SafePal Card Transfers (Verified Cardholders Only)
-- ============================================================================
-- Filters spend events to only include wallets that hold the SafePal Card NFT.
-- Uses a semi-join (WHERE IN) to avoid row duplication from multiple mints.
-- ============================================================================
select
    s.tx_hash,
    s.event_index,
    s.date,
    s.wallet_address as from_address,
    'arbitrum' as chain,
    case
        when s.currency_contract = lower('0xbe00f3db78688d9704bcb4e0a827aea3a9cc0d62') then 'USD'
        when s.currency_contract = lower('0x2c5d06f591d0d8cd43ac232c2b654475a142c7da') then 'EUR'
        when s.currency_contract = lower('0xd41f1f0cf89fd239ca4c1f8e8ada46345c86b0a4') then 'CHF'
        when s.currency_contract = lower('0x7288ac74d211735374a23707d1518dcbbc0144fd') then 'CNY'
        else 'UNKNOWN'
    end as token,
    s.transfer_volume
from {{ ref("fact_safepal_spends") }} s
where
    s.wallet_address in (select wallet_address from {{ ref("fact_safepal_mints") }})
    and s.transfer_volume is not null
    {% if is_incremental() %}
        and s.date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
