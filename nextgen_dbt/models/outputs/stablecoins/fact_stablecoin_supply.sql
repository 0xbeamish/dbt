{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="stablecoin_supply",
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

-- OUTPUTS.STABLECOINS: Cross-VM stablecoin balances (supply)
-- UNION of EVM and SVM enriched balances filtered to stablecoins.
-- Aligns columns across VMs for a single cross-chain stablecoin supply table.
--
-- EVM source: vw_evm_address_balances_enriched (token_asset_class = 'stablecoin')
-- SVM source: vw_svm_address_balances_enriched (token_asset_class = 'stablecoin')

select
    block_date,
    address,
    contract_address,
    balance_native,
    balance_usd,
    price_usd,
    token_symbol as symbol,
    artemis_chain_id,
    chain,
    vm_type
from {{ ref("vw_evm_address_balances_enriched") }}
where token_asset_class = 'stablecoin'
    and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}

union all

select
    block_date,
    address,
    contract_address,
    balance_native,
    balance_usd,
    price_usd,
    symbol,
    artemis_chain_id,
    chain,
    vm_type
from {{ ref("vw_svm_address_balances_enriched") }}
where token_asset_class = 'stablecoin'
    and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
