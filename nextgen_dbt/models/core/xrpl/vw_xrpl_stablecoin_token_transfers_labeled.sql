{{ config(
    alias="vw_stablecoin_token_transfers_labeled",
    materialized="view",
    database="GOLD",
    schema="XRPL",
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    group="xrpl_core"
) }}

-- GOLD.XRPL: Labeled token transfers view — entity classification + P2P detection
--
-- Reads from vw_xrpl_stablecoin_token_transfers_enriched (enriched view) to pick up
-- decimals/pricing (amount_native, amount_usd, price_usd, token_symbol),
-- protocol contracts, and supply impact flags.
--
-- Additional joins:
--   1. Legacy PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD for address labels
--
-- No EOA detection: XRPL has no smart contracts at the protocol level — every
-- account is signer-controlled. is_from_wallet and is_to_wallet are set to
-- NULL, which makes COALESCE(NULL, TRUE) = TRUE in the classify macro, treating
-- all unlabeled addresses as wallets by default. This is the correct XRPL
-- behavior since any account can initiate a transaction. Mirrors SVM precedent.
--
-- IMPORTANT: Currently uses the LEGACY address labels table (PC_DBT_DB.PROD).
-- When the nextgen dim_address_labels is built for XRPL, update the join to use ref().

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

    -- NO EOA DETECTION — XRPL has no smart contracts at the protocol layer.
    -- Every XRPL account is signer-controlled. Mirrors SVM precedent.
    null::boolean as is_from_wallet,
    null::boolean as is_to_wallet,

    -- P2P CLASSIFICATION
    -- Classifies each transfer as p2p, cex_deposit, cex_withdrawal, defi_deposit, etc.
    -- EOA wallet flags are NULL (XRPL has no EOA/contract distinction); COALESCE(NULL, TRUE)
    -- treats all unlabeled addresses as wallets.
    -- Supply flags come from the enriched view.
    {{ classify_labeled_transfer_type(
        'fl', 'tl',
        is_from_wallet_expr='null',
        is_to_wallet_expr='null',
        is_mint_expr='tt.is_supply_increase_mint',
        is_burn_expr='tt.is_supply_decrease_burn'
    ) }} as labeled_transfer_type

from {{ ref("vw_xrpl_stablecoin_token_transfers_enriched") }} tt
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join {{ source('LEGACY_PROD', 'dim_all_addresses_labeled_gold') }} fl
    on tt.from_address = fl.address
    and tt.chain = fl.chain
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join {{ source('LEGACY_PROD', 'dim_all_addresses_labeled_gold') }} tl
    on tt.to_address = tl.address
    and tt.chain = tl.chain
