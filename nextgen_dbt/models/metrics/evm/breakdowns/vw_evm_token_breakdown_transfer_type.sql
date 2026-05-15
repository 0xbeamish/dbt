{{ config(
    alias="evm_token_breakdown_transfer_type",
    materialized="view",
    database="CORE",
    schema="METRICS",
    group="metrics_evm",
    snowflake_warehouse='NEXTGEN_EVM_XS'
) }}

-- Thin-slice breakdown by transfer type per chain × symbol × labeled_transfer_type.
-- Caveat: SUMming unique_senders/unique_receivers across contracts within a symbol
-- over-counts senders who transact on multiple contracts for that symbol. Consumers
-- needing chain-level or symbol-level DAU should use the §1.3 grain-gap cubes.
--
-- v1 stablecoin-scoped via the explicit WHERE below.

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
from {{ ref("agg_daily_evm_token_transfer_metrics") }}
where token_asset_class = 'stablecoin'
group by 1, 2, 3, 4
