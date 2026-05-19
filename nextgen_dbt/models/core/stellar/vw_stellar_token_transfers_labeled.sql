{{ config(
    alias='vw_token_transfers_labeled',
    materialized='view',
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    group='stellar_core'
) }}

{# GOLD.STELLAR: Labeled general token transfers view.

   Mirrors vw_evm_token_transfers_labeled but over the general Stellar
   enriched view (NOT stablecoin-scoped). Downstream cubes filter to
   stablecoin at query time.

   Joins:
     1. LEGACY_PROD.dim_all_addresses_labeled_gold on from_address (per-chain)
     2. LEGACY_PROD.dim_all_addresses_labeled_gold on to_address (per-chain)

   No EOA detection: Stellar has no EOA / contract distinction at the
   classic-account level. is_from_wallet / is_to_wallet are NULL; the
   classify_labeled_transfer_type macro defaults unlabeled addresses to
   wallet-treatment (COALESCE(NULL, TRUE) = TRUE). Soroban contracts
   (C-prefix) could be classified as non-wallet via address_type_from/to
   in a follow-up.

   TODO: replace LEGACY_PROD.dim_all_addresses_labeled_gold with
   ref("dim_address_labels") once nextgen address-labels dim lands.

   Address case: Stellar Base32 case-sensitive. Direct-equality joins
   with per-chain scope (legacy label dim is multi-chain). No lower(). #}

select
    tt.*,

    -- From-address labels
    fl.name as from_label_name,
    fl.friendly_name as from_friendly_name,
    fl.artemis_application_id as from_application_id,
    fl.artemis_category_id as from_category_id,
    fl.artemis_sub_category_id as from_sub_category_id,
    fl.address_type as from_label_address_type,
    fl.type as from_entity_type,

    -- To-address labels
    tl.name as to_label_name,
    tl.friendly_name as to_friendly_name,
    tl.artemis_application_id as to_application_id,
    tl.artemis_category_id as to_category_id,
    tl.artemis_sub_category_id as to_sub_category_id,
    tl.address_type as to_label_address_type,
    tl.type as to_entity_type,

    -- No EOA distinction on Stellar — both flags NULL (see header).
    null::boolean as is_from_wallet,
    null::boolean as is_to_wallet,

    {{ classify_labeled_transfer_type(
        'fl', 'tl',
        is_from_wallet_expr='null',
        is_to_wallet_expr='null',
        is_mint_expr='tt.is_supply_increase_mint',
        is_burn_expr='tt.is_supply_decrease_burn'
    ) }} as labeled_transfer_type

from {{ ref('vw_stellar_token_transfers_enriched') }} tt
left join {{ source('LEGACY_PROD', 'dim_all_addresses_labeled_gold') }} fl
    on tt.from_address = fl.address
    and tt.chain = fl.chain
left join {{ source('LEGACY_PROD', 'dim_all_addresses_labeled_gold') }} tl
    on tt.to_address = tl.address
    and tt.chain = tl.chain
