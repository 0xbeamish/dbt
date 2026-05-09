{{ config(
    alias="vw_token_transfers_labeled",
    materialized="view",
    database="GOLD",
    schema="MOVEVM",
    snowflake_warehouse='NEXTGEN_MOVEVM_LARGE',
    group="movevm_core"
) }}

-- GOLD.MOVEVM: Generic labeled token transfers view — all tokens, mirrors vw_evm_token_transfers_labeled.
--
-- Reads from vw_movevm_token_transfers_enriched to pick up decimals/pricing
-- (amount_native, amount_usd, price_usd, symbol), transfer_category, protocol
-- contracts, and supply impact flags.
--
-- Additional joins:
--   1. Legacy PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD for address labels (from + to)
--
-- No EOA detection: every Aptos account is a Move resource account, so the
-- contract-vs-EOA distinction collapses (mirrors SVM's labeled view).
-- is_from_wallet / is_to_wallet are NULL → COALESCE(NULL, TRUE) = TRUE in
-- classify_labeled_transfer_type, treating all unlabeled addresses as wallets.
--
-- IMPORTANT: Currently uses the LEGACY address labels table (PC_DBT_DB.PROD).
-- When the nextgen dim_address_labels is built for MoveVM, update the join to use ref().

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

    -- NO EOA DETECTION — MoveVM has no EOA concept (mirrors SVM)
    null::boolean as is_from_wallet,
    null::boolean as is_to_wallet,

    -- P2P CLASSIFICATION
    -- Classifies each transfer as p2p, cex_deposit, cex_withdrawal, defi_deposit, etc.
    -- EOA wallet flags are NULL (MoveVM has no EOA concept); COALESCE(NULL, TRUE)
    -- treats all unlabeled addresses as wallets.
    -- Supply flags come from the enriched view (via protocol contract joins).
    {{ classify_labeled_transfer_type(
        'fl', 'tl',
        is_from_wallet_expr='null',
        is_to_wallet_expr='null',
        is_mint_expr='tt.is_supply_increase_mint',
        is_burn_expr='tt.is_supply_decrease_burn'
    ) }} as labeled_transfer_type

from {{ ref("vw_movevm_token_transfers_enriched") }} tt
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join {{ source('LEGACY_PROD', 'dim_all_addresses_labeled_gold') }} fl
    on tt.from_address = fl.address
    and tt.chain = fl.chain
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join {{ source('LEGACY_PROD', 'dim_all_addresses_labeled_gold') }} tl
    on tt.to_address = tl.address
    and tt.chain = tl.chain
