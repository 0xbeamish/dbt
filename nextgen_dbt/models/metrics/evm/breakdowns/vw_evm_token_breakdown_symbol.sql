{{ config(
    alias="evm_token_breakdown_symbol",
    materialized="view",
    database="CORE",
    schema="METRICS",
    group="metrics_evm",
    snowflake_warehouse='NEXTGEN_EVM_XS'
) }}

-- Thin-slice breakdown by token symbol — rolled up from agg_daily_evm_token_transfer_metrics.
-- v1 stablecoin-scoped via the explicit WHERE below (redundant with cube cheat filter
-- today; explicit so view scope holds when cube widens post-Phase 3+).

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
from {{ ref("agg_daily_evm_token_transfer_metrics") }}
where token_asset_class = 'stablecoin'
group by 1, 2, 3
