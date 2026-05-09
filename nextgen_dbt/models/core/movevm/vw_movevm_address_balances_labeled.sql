{{ config(
    alias="vw_address_balances_labeled",
    materialized="view",
    database="GOLD",
    schema="MOVEVM",
    snowflake_warehouse='NEXTGEN_MOVEVM_LARGE',
    group="movevm_core"
) }}

-- Labeled address balances view — entity classification on top of enriched.
--
-- Reads from vw_movevm_address_balances_enriched to pick up decimals, pricing,
-- token identity, and reserve flag.
--
-- Additional join:
--   - Legacy PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD for address labels
--
-- No is_wallet / EOA detection: every Aptos account is a Move resource account,
-- so the EOA-vs-contract distinction collapses (mirrors SVM's labeled view).
--
-- Currently uses the LEGACY address labels table (PC_DBT_DB.PROD).
-- When the nextgen dim_address_labels is built, update the join to use ref().

select
    ab.*,

    -- ADDRESS LABELS
    al.name as label_name,
    al.friendly_name as label_friendly_name,
    al.artemis_application_id as application_id,
    al.artemis_category_id as category_id,
    al.artemis_sub_category_id as sub_category_id,
    al.address_type as label_address_type,
    al.type as entity_type

from {{ ref("vw_movevm_address_balances_enriched") }} ab
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join {{ source('LEGACY_PROD', 'dim_all_addresses_labeled_gold') }} al
    on ab.address = al.address
    and ab.chain = al.chain
