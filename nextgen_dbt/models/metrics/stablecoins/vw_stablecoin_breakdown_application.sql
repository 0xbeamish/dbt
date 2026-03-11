{{ config(
    alias="stablecoin_breakdown_application",
    materialized="view",
    database="CORE",
    schema="METRICS",
    group="metrics"
) }}

-- Breakdown by application: Daily stablecoin metrics grouped by from/to application
-- Shows flows between specific applications (e.g., uniswap→binance)

select
    block_date,
    artemis_chain_id,
    from_application_id,
    to_application_id,
    labeled_transfer_type,
    sum(transfer_volume_usd) as transfer_volume_usd,
    sum(transfer_volume_native) as transfer_volume_native,
    sum(transfer_count) as transfer_count,
    sum(unique_transactions) as unique_transactions
from {{ ref("agg_daily_stablecoin_metrics") }}
group by 1, 2, 3, 4, 5
