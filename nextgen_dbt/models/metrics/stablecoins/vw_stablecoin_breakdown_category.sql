{{ config(
    alias="stablecoin_breakdown_category",
    materialized="view",
    database="CORE",
    schema="METRICS",
    group="metrics"
) }}

-- Breakdown by category: Daily stablecoin metrics grouped by from/to category
-- Shows flows between category types (e.g., wallet→cex, defi→wallet)

select
    block_date,
    artemis_chain_id,
    from_category_id,
    to_category_id,
    labeled_transfer_type,
    sum(transfer_volume_usd) as transfer_volume_usd,
    sum(transfer_volume_native) as transfer_volume_native,
    sum(transfer_count) as transfer_count,
    sum(unique_transactions) as unique_transactions,
    sum(mint_volume_usd) as mint_volume_usd,
    sum(burn_volume_usd) as burn_volume_usd
from {{ ref("agg_daily_stablecoin_metrics") }}
group by 1, 2, 3, 4, 5
