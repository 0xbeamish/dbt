{{ config(
    alias="stablecoin_breakdown_chain",
    materialized="view",
    database="CORE",
    schema="METRICS",
    group="metrics"
) }}

-- Breakdown by chain: Daily stablecoin metrics aggregated per chain
-- Rolls up all categories, applications, and transfer types

select
    block_date,
    artemis_chain_id,
    sum(transfer_volume_usd) as transfer_volume_usd,
    sum(transfer_volume_native) as transfer_volume_native,
    sum(transfer_count) as transfer_count,
    sum(unique_transactions) as unique_transactions,
    sum(mint_volume_usd) as mint_volume_usd,
    sum(burn_volume_usd) as burn_volume_usd,
    sum(release_volume_usd) as release_volume_usd,
    sum(deposit_volume_usd) as deposit_volume_usd
from {{ ref("agg_daily_stablecoin_metrics") }}
group by 1, 2
