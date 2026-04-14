{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="stablecoin_transfers",
    materialized="incremental",
    unique_key=["block_date", "vm_type", "artemis_chain_id"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["vm_type", "artemis_chain_id", "block_date"],
    database="GOLD",
    schema="STABLECOINS",
    group="outputs"
) }}

-- OUTPUTS.STABLECOINS: Cross-VM stablecoin transfers
-- UNION of EVM and SVM enriched transfers filtered to stablecoins.
-- Aligns columns across VMs for a single cross-chain stablecoin transfer table.
--
-- EVM source: vw_evm_token_transfers_enriched (token_asset_class = 'stablecoin')
-- SVM source: vw_svm_token_transfers_enriched (token_asset_class = 'stablecoin')
--
-- Column alignment notes:
--   EVM: transaction_hash, event_index, token_symbol, transfer_category
--   SVM: tx_hash, transfer_index, symbol, transfer_type

select
    block_date,
    block_timestamp,
    transaction_hash as tx_hash,
    event_index as transfer_index,
    from_address,
    to_address,
    amount_raw,
    amount_native,
    amount_usd,
    price_usd,
    contract_address,
    token_symbol as symbol,
    transfer_category as transfer_type,
    artemis_chain_id,
    chain,
    vm_type
from {{ ref("vw_evm_token_transfers_enriched") }}
where token_asset_class = 'stablecoin'
    and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}

union all

select
    block_date,
    block_timestamp,
    tx_hash,
    transfer_index,
    from_address,
    to_address,
    amount_raw,
    amount_native,
    amount_usd,
    price_usd,
    contract_address,
    symbol,
    transfer_type,
    artemis_chain_id,
    chain,
    vm_type
from {{ ref("vw_svm_token_transfers_enriched") }}
where token_asset_class = 'stablecoin'
    and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
