{{ config(
    alias="ez_stablecoin_metrics",
    materialized="view",
    database="GOLD",
    schema="STABLECOINS",
    group="outputs"
) }}

-- OUTPUTS.STABLECOINS: Simple view on chain+symbol breakdown for analyst consumption.
-- Provides the most granular standard breakdown without datahub overhead.

select
    block_date,
    chain,
    chain_display_name,
    symbol,
    vm_type,
    stablecoin_dau,
    stablecoin_transfer_volume,
    stablecoin_daily_txns,
    stablecoin_avg_txn_value
from {{ ref("agg_stablecoin_metrics_by_chain_symbol") }}
