{{ config(
    alias="token_breakdown_symbol",
    materialized="view",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    snowflake_warehouse='NEXTGEN_EVM_XS'
) }}

-- Thin-slice breakdown by token symbol — rolled up from
-- agg_daily_evm_transfer_metrics_chain_contract_transfer_type. v1 stablecoin universe
-- scope is baked into the upstream cube via legacy_all_filter; post-rename the cube
-- no longer carries token_asset_class as a grain column. Surfaces `_observed` flavor.

select
    block_date,
    artemis_chain_id,
    token_symbol,
    sum(transfer_volume_usd_observed) as transfer_volume_usd,
    sum(transfer_volume_native_observed) as transfer_volume_native,
    sum(transfer_count_observed) as transfer_count,
    sum(unique_transactions_observed) as unique_transactions,
    sum(mint_volume_usd_observed) as mint_volume_usd,
    sum(burn_volume_usd_observed) as burn_volume_usd,
    sum(release_volume_usd_observed) as release_volume_usd,
    sum(deposit_volume_usd_observed) as deposit_volume_usd
from {{ ref("agg_daily_evm_transfer_metrics_chain_contract_transfer_type") }}
group by 1, 2, 3
