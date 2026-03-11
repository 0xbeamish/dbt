{{ config(
    alias="stablecoin_breakdown_transfer_type",
    materialized="view",
    database="CORE",
    schema="METRICS",
    group="metrics"
) }}

-- Breakdown by transfer type: Daily stablecoin metrics per labeled_transfer_type
-- Shows volume/count for each category: p2p, cex_deposit, cex_withdrawal,
-- defi_deposit, defi_withdrawal, bridge_transfer, etc.

select
    block_date,
    artemis_chain_id,
    token_symbol,
    labeled_transfer_type,
    sum(transfer_volume_usd) as transfer_volume_usd,
    sum(transfer_volume_native) as transfer_volume_native,
    sum(transfer_count) as transfer_count,
    sum(unique_transactions) as unique_transactions,
    sum(unique_senders) as unique_senders,
    sum(unique_receivers) as unique_receivers
from {{ ref("agg_daily_stablecoin_metrics") }}
group by 1, 2, 3, 4
