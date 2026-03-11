{{ config(
    alias="stablecoin_breakdown_symbol",
    materialized="view",
    database="CORE",
    schema="METRICS",
    group="metrics"
) }}

-- Breakdown by token symbol: Daily stablecoin metrics per token per chain

select
    block_date,
    artemis_chain_id,
    token_symbol,
    sum(transfer_volume_usd) as transfer_volume_usd,
    sum(transfer_volume_native) as transfer_volume_native,
    sum(transfer_count) as transfer_count,
    sum(unique_transactions) as unique_transactions,
    sum(mint_volume_usd) as mint_volume_usd,
    sum(burn_volume_usd) as burn_volume_usd,
    sum(release_volume_usd) as release_volume_usd,
    sum(deposit_volume_usd) as deposit_volume_usd
from {{ ref("agg_daily_stablecoin_metrics") }}
group by 1, 2, 3
