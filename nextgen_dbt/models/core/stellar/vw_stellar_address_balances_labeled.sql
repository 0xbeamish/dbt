{{ config(
    alias='vw_address_balances_labeled',
    materialized='view',
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    group='stellar_core'
) }}

{# GOLD.STELLAR.VW_ADDRESS_BALANCES_LABELED — labeled balances.

   Mirrors vw_evm_address_balances_labeled: reads
   vw_stellar_address_balances_enriched and joins
   LEGACY_PROD.dim_all_addresses_labeled_gold for address labels.

   No EOA detection — Stellar has no classic-account EOA / contract
   distinction. EVM's `is_wallet` (TRUE if address has ever initiated a
   tx) doesn't translate; Soroban contracts (C-prefix) could be flagged
   via address_type but that's a follow-up.

   TODO: Replace LEGACY_PROD.dim_all_addresses_labeled_gold with
   ref('dim_address_labels') when the nextgen address-labels dim lands.

   Address case: Stellar Base32 case-sensitive. Direct equality join +
   per-chain scope. NO lower(). #}

select
    ab.*,

    -- Address labels
    al.name as label_name,
    al.friendly_name as label_friendly_name,
    al.artemis_application_id as application_id,
    al.artemis_category_id as category_id,
    al.artemis_sub_category_id as sub_category_id,
    al.address_type as label_address_type,
    al.type as entity_type,

    -- No EOA distinction on Stellar — flag NULL (consumers default to
    -- wallet-treatment via COALESCE).
    null::boolean as is_wallet

from {{ ref('vw_stellar_address_balances_enriched') }} ab
left join {{ source('LEGACY_PROD', 'dim_all_addresses_labeled_gold') }} al
    on ab.address = al.address
    and ab.chain = al.chain
