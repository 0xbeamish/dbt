{{ config(
    alias="vw_address_balances_labeled",
    materialized="view",
    database="GOLD",
    schema="EVM",
    group="evm_core",
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Labeled address balances view — entity/wallet classification
--
-- Reads from vw_evm_address_balances_enriched to pick up decimals, pricing,
-- token identity, reserve detection, and circulating supply columns.
--
-- Additional joins:
--   1. Legacy PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD for address labels
--   2. eoa_addresses for is_wallet (EOA = externally owned account)
--
-- is_wallet: TRUE if the address has ever initiated a transaction (only EOAs can
-- do this on EVM). Used for filtering to retail/P2P balances.
--
-- IMPORTANT: dim_protocol_contracts (joined in the enriched view) classifies
-- deployed smart contracts + protocol ownership. dim_address_labels (joined here)
-- classifies wallets/entities (Coinbase, geography, bots).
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
    al.type as entity_type,

    -- EOA DETECTION (is_wallet)
    eoa.address is not null as is_wallet

from {{ ref("vw_evm_address_balances_enriched") }} ab
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD al
    on ab.address = al.address
    and ab.chain = al.chain
left join {{ ref("eoa_addresses") }} eoa
    on ab.address = eoa.address
    and ab.chain = eoa.chain
