{{ config(
    alias="vw_address_balances_labeled",
    materialized="view",
    database="CORE",
    schema="SVM",
    group="svm_core"
) }}

-- CORE.SVM: Labeled address balances view
--
-- Reads from vw_svm_address_balances_enriched to pick up decimals, pricing,
-- and token identity columns.
--
-- Additional joins:
--   1. Legacy PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD for address labels
--
-- IMPORTANT: Currently uses the LEGACY address labels table (PC_DBT_DB.PROD).
-- When the nextgen dim_address_labels is built for SVM, update the join to use ref().
-- SVM has no EOA concept (no is_wallet flag) — all accounts can sign transactions.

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

from {{ ref("vw_svm_address_balances_enriched") }} ab
left join PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD al
    on ab.address = al.address
    and ab.chain = al.chain
