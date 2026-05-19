{# Disabled: depends on vw_tvm_address_balances_enriched which is disabled.
   Re-enable together with the address-balances chain (issue #4809). #}
{{ config(
    enabled=false,
    alias="vw_address_balances_labeled",
    materialized="view",
    database="GOLD",
    schema="TVM",
    snowflake_warehouse='NEXTGEN_TON_LARGE',
    group="tvm_core"
) }}

-- GOLD.TVM: Labeled address balances view — entity / wallet classification
--
-- Reads from vw_tvm_address_balances_enriched to pick up pricing,
-- token identity, and reserve detection. Adds address-level labels
-- from the legacy DIM_ALL_ADDRESSES_LABELED_GOLD dim.
--
-- No EOA detection: TON has no EOA / smart-contract distinction at the
-- protocol level — every account can sign messages. is_wallet is NULL
-- (same default as the TVM stablecoin labeled view).
--
-- IMPORTANT: dim_protocol_contracts (joined in the enriched view)
-- classifies deployed jetton master / wallet / treasury contracts.
-- DIM_ALL_ADDRESSES_LABELED_GOLD (joined here) classifies wallets /
-- entities (CEX hot wallets, geography, named entities).
--
-- Currently uses the LEGACY address labels table (PC_DBT_DB.PROD).
-- When the nextgen dim_address_labels lands for TVM, swap the join to use ref().

select
    ab.*,

    -- ADDRESS LABELS
    al.name as label_name,
    al.friendly_name as label_friendly_name,
    al.artemis_application_id as application_id,
    al.artemis_category_id as category_id,
    al.artemis_sub_category_id as sub_category_id,
    al.address_type as label_address_type,
    al.type as entity_type,

    -- NO EOA DETECTION — TON has no EOA concept
    null::boolean as is_wallet

from {{ ref("vw_tvm_address_balances_enriched") }} ab
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD al
    on ab.address = al.address
    and ab.chain = al.chain
