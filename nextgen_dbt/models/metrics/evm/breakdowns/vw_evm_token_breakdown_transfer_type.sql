{{ config(
    alias="token_breakdown_transfer_type",
    materialized="view",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    snowflake_warehouse='NEXTGEN_EVM_XS'
) }}

-- Thin-slice breakdown by transfer type per chain × symbol × labeled_transfer_type.
-- Caveat: SUMming unique_senders/unique_receivers across contracts within a symbol
-- over-counts senders who transact on multiple contracts for that symbol. Consumers
-- needing chain-level or symbol-level DAU should use the grain-gap cubes (per the
-- naming-conventions doc — `agg_daily_evm_transfer_metrics_chain_asset_class` for
-- chain-level, `agg_daily_evm_transfer_metrics_symbol` for symbol-level).
--
-- v1 stablecoin universe scope is baked into the upstream cube via legacy_all_filter;
-- post-rename the cube no longer carries token_asset_class as a grain column.
-- Surfaces `_observed` flavor.

select
    block_date,
    artemis_chain_id,
    token_symbol,
    labeled_transfer_type,
    sum(transfer_volume_usd_observed) as transfer_volume_usd,
    sum(transfer_volume_native_observed) as transfer_volume_native,
    sum(transfer_count_observed) as transfer_count,
    sum(unique_transactions_observed) as unique_transactions,
    sum(unique_senders_observed) as unique_senders,
    sum(unique_receivers_observed) as unique_receivers
from {{ ref("agg_daily_evm_transfer_metrics_chain_contract_transfer_type") }}
group by 1, 2, 3, 4
