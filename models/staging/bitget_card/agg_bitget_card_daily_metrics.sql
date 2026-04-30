{{
    config(
        materialized="incremental",
        snowflake_warehouse='BITGET',
        incremental_strategy="merge",
        unique_key=["date", "token"],
    )
}}

-- ============================================================================
-- Bitget Card Daily Aggregated Metrics
-- ============================================================================
-- Pre-aggregates fact_bitget_card_transfers to daily grain for efficient
-- downstream consumption by ez_bitget_card_metrics.
--
-- Metrics:
--   daa              = daily active addresses (unique spender wallets)
--   txn_count        = number of card transactions
--   transfer_volume  = total spend volume converted to USD
-- ============================================================================
select
    date,
    token,
    count(distinct from_address) as dau,
    count(*) as txns,
    sum(transfer_volume) as transfer_volume
from {{ ref("fact_bitget_card_transfers") }}
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
group by date, token
