{{ config(
    alias="stablecoin_datahub",
    materialized="table",
    database="GOLD",
    schema="STABLECOINS",
    group="outputs"
) }}

-- OUTPUTS.STABLECOINS: DataHub union of all stablecoin breakdowns
-- UNION of chain+symbol, chain-only, and symbol-only breakdowns.
-- Dimensions not present in a breakdown are NULL.
-- This is the single table DataHub consumers should query.

select
    block_date,
    chain,
    chain_display_name,
    symbol,
    vm_type,
    'by_chain_symbol' as breakdown_type,
    stablecoin_dau,
    stablecoin_transfer_volume,
    stablecoin_daily_txns,
    stablecoin_avg_txn_value
from {{ ref("agg_stablecoin_metrics_by_chain_symbol") }}

union all

select
    block_date,
    chain,
    chain_display_name,
    null::varchar as symbol,
    vm_type,
    'by_chain' as breakdown_type,
    stablecoin_dau,
    stablecoin_transfer_volume,
    stablecoin_daily_txns,
    stablecoin_avg_txn_value
from {{ ref("agg_stablecoin_metrics_by_chain") }}

union all

select
    block_date,
    null::varchar as chain,
    null::varchar as chain_display_name,
    symbol,
    null::varchar as vm_type,
    'by_symbol' as breakdown_type,
    stablecoin_dau,
    stablecoin_transfer_volume,
    stablecoin_daily_txns,
    stablecoin_avg_txn_value
from {{ ref("agg_stablecoin_metrics_by_symbol") }}
