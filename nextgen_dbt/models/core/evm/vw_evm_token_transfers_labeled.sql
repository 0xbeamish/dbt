{{ config(
    alias="vw_token_transfers_labeled",
    materialized="view",
    database="GOLD",
    schema="EVM",
    group="evm_core",
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Labeled token transfers view — entity/wallet classification + EOA detection
--
-- Reads from vw_evm_token_transfers_enriched (enriched view) to pick up
-- decimals/pricing (amount_native, amount_usd, price_usd, token_symbol),
-- event classification, protocol contracts, and supply impact flags.
--
-- Additional joins:
--   1. Legacy PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD for address labels
--   2. eoa_addresses for is_wallet (EOA = externally owned account)
--
-- is_from_wallet / is_to_wallet: TRUE if the address has ever initiated a transaction
-- (only EOAs can do this on EVM). Used for P2P stablecoin metrics filtering.
--
-- IMPORTANT: dim_address_labels is NOT the same as dim_protocol_contracts:
--   - dim_protocol_contracts = deployed smart contracts + protocol ownership (enriched view)
--   - dim_address_labels = wallet/entity classification (this view)
--
-- Currently uses the LEGACY address labels table (PC_DBT_DB.PROD).
-- When the nextgen dim_address_labels is built, update the join to use ref() instead.

select
    tt.*,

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
    -- Uses EOA detection (eoa_addresses) for is_wallet and enriched view supply flags for mint/burn.
    {{ classify_labeled_transfer_type(
        'fl', 'tl',
        is_from_wallet_expr='eoa_from.address is not null',
        is_to_wallet_expr='eoa_to.address is not null',
        is_mint_expr='tt.is_supply_increase_mint',
        is_burn_expr='tt.is_supply_decrease_burn'
    ) }} as labeled_transfer_type

from {{ ref("vw_evm_token_transfers_enriched") }} tt
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD fl
    on tt.from_address = fl.address
    and tt.chain = fl.chain
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD tl
    on tt.to_address = tl.address
    and tt.chain = tl.chain
-- TODO: eoa_addresses is a nextgen asset — no replacement needed
left join {{ ref("eoa_addresses") }} eoa_from
    on tt.from_address = eoa_from.address
    and tt.chain = eoa_from.chain
left join {{ ref("eoa_addresses") }} eoa_to
    on tt.to_address = eoa_to.address
    and tt.chain = eoa_to.chain
