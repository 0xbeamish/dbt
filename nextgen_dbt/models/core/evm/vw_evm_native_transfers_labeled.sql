{{ config(
    alias="vw_native_transfers_labeled",
    materialized="view",
    database="GOLD",
    schema="EVM",
    group="evm_core",
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Labeled native transfers view — entity/wallet classification + EOA detection + P2P classification
--
-- Reads from fact_evm_native_transfers (base table with pricing already materialized)
-- and adds address labels, EOA detection, and transfer type classification.
--
-- Additional joins:
--   1. gold_chains_metadata → chain column (native_transfers only has artemis_chain_id)
--   2. Legacy PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD for address labels
--   3. eoa_addresses for is_wallet (EOA = externally owned account)
--
-- Key difference from vw_evm_token_transfers_labeled:
--   - No enriched view intermediary — pricing is already on the base table
--   - Requires gold_chains_metadata join to get chain column for label + EOA joins
--   - Exposes native_transfer_source for gas fee filtering in P2P metrics
--
-- is_from_wallet / is_to_wallet: TRUE if the address has ever initiated a transaction
-- (only EOAs can do this on EVM). Used for P2P classification.
--
-- labeled_transfer_type: P2P classification (p2p, cex_deposit, defi_deposit, etc.)
-- derived from address labels + EOA detection via classify_labeled_transfer_type macro.
--
-- native_transfer_source: 'trace', 'gas_fee', or 'tx_value' — used downstream to
-- exclude gas fees from P2P metrics (gas fees are protocol fees, not person-to-person).
--
-- Currently uses the LEGACY address labels table (PC_DBT_DB.PROD).
-- When the nextgen dim_address_labels is built, update the join to use ref() instead.

select
    nt.block_timestamp,
    nt.block_date,
    nt.block_number,
    nt.transaction_hash,
    nt.transaction_index,
    nt.event_index,
    nt.trace_index,
    nt.contract_address,
    nt.from_address,
    nt.to_address,
    nt.amount_raw,
    nt.amount_native,
    nt.amount_usd,
    nt.price_usd,
    nt.token_symbol,
    nt.transfer_type,
    nt.is_mint,
    nt.is_burn,
    nt.native_transfer_source,
    nt.artemis_chain_id,
    nt.vm_type,
    nt.source_system,
    c.chain,

    -- FROM ADDRESS LABELS
    fl.name as from_label_name,
    fl.friendly_name as from_friendly_name,
    fl.artemis_application_id as from_application_id,
    fl.artemis_category_id as from_category_id,
    fl.artemis_sub_category_id as from_sub_category_id,
    fl.address_type as from_label_address_type,
    fl.type as from_entity_type,

    -- TO ADDRESS LABELS
    tl.name as to_label_name,
    tl.friendly_name as to_friendly_name,
    tl.artemis_application_id as to_application_id,
    tl.artemis_category_id as to_category_id,
    tl.artemis_sub_category_id as to_sub_category_id,
    tl.address_type as to_label_address_type,
    tl.type as to_entity_type,

    -- EOA DETECTION (is_wallet)
    eoa_from.address is not null as is_from_wallet,
    eoa_to.address is not null as is_to_wallet,

    -- P2P CLASSIFICATION
    -- Classifies each transfer as p2p, cex_deposit, cex_withdrawal, defi_deposit, etc.
    -- Uses EOA detection (eoa_addresses) for is_wallet and base table flags for mint/burn.
    -- Note: is_mint and is_burn are always false for native transfers, so the macro
    -- will never classify a native transfer as 'mint' or 'burn'.
    {{ classify_labeled_transfer_type(
        'fl', 'tl',
        is_from_wallet_expr='eoa_from.address is not null',
        is_to_wallet_expr='eoa_to.address is not null',
        is_mint_expr='nt.is_mint',
        is_burn_expr='nt.is_burn'
    ) }} as labeled_transfer_type

from {{ ref("fact_evm_native_transfers") }} nt
inner join {{ ref("gold_chains_metadata") }} c
    on nt.artemis_chain_id = c.artemis_chain_id
    and c.is_current = true
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD fl
    on nt.from_address = fl.address
    and c.chain = fl.chain
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD tl
    on nt.to_address = tl.address
    and c.chain = tl.chain
left join {{ ref("eoa_addresses") }} eoa_from
    on nt.from_address = eoa_from.address
    and c.chain = eoa_from.chain
left join {{ ref("eoa_addresses") }} eoa_to
    on nt.to_address = eoa_to.address
    and c.chain = eoa_to.chain
