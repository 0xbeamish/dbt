{{ config(
    alias="vw_transactions_labeled",
    materialized="view",
    database="GOLD",
    schema="EVM",
    group="evm_core",
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Labeled transactions view — entity/wallet classification + EOA detection
--
-- Reads from vw_evm_transactions_enriched (enriched view) to pick up
-- gas pricing (gas_usd, native_token_price_usd) and protocol contracts
-- classification (to_protocol_code, to_contract_type, etc.).
--
-- Additional joins:
--   1. Legacy PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD on to_address → app/category labels
--   2. Legacy PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD on from_address → sender labels
--   3. eoa_addresses on from_address → is_from_wallet
--   4. eoa_addresses on to_address → is_to_wallet
--
-- Category fallback: if to_address has no label but the transaction is a simple
-- native transfer (input_data = '0x', value > 0), category defaults to 'EOA'.
-- This matches the legacy fact_{chain}_transactions_v2 behavior.
--
-- is_from_wallet / is_to_wallet: TRUE if the address has ever initiated a
-- transaction (only EOAs can do this on EVM). Used for P2P metrics filtering.
--
-- IMPORTANT: dim_address_labels is NOT the same as dim_protocol_contracts:
--   - dim_protocol_contracts = deployed smart contracts + protocol ownership (enriched view)
--   - dim_address_labels = wallet/entity classification (this view)
--
-- Currently uses the LEGACY address labels table (PC_DBT_DB.PROD).
-- When the nextgen dim_address_labels is built, update the join to use ref() instead.

select
    tt.*,

    -- TO ADDRESS LABELS (primary — this is the "contract" the tx interacts with)
    -- Column names (app, category, sub_category, friendly_name, name) use legacy-compatible
    -- short names rather than the to_* prefix convention used in token_transfers_labeled.
    -- This matches the legacy fact_{chain}_transactions_v2 schema consumed by the
    -- get_fundamental_data_for_chain* macro family (macros/metrics/).
    tl.name as name,
    tl.artemis_application_id as app,
    tl.friendly_name as friendly_name,
    tl.artemis_sub_category_id as sub_category,
    tl.address_type as to_label_address_type,
    -- Category fallback: if to_address has a label, use it. Otherwise, if the tx
    -- is a simple native transfer (empty calldata, nonzero value, has a recipient),
    -- classify as 'EOA'. NULL input_data is NOT treated as empty — conservative choice
    -- for chains where the source doesn't provide it (Tron, Kaia/Dune, Tempo).
    -- tx_succeeded is intentionally NOT checked here — matches legacy behavior.
    case
        when tl.artemis_category_id is not null then tl.artemis_category_id
        when tt.input_data = '0x' and tt.value > 0 and tt.to_address is not null then 'EOA'
        else null
    end as category,

    -- FROM ADDRESS LABELS (sender classification)
    fl.name as from_label_name,
    fl.friendly_name as from_friendly_name,
    fl.artemis_application_id as from_application_id,
    fl.artemis_category_id as from_category_id,
    fl.artemis_sub_category_id as from_sub_category_id,
    fl.address_type as from_label_address_type,
    fl.type as from_entity_type,

    -- RAW TO ADDRESS FIELDS (to_category_id is pre-fallback; category has the EOA fallback)
    tl.artemis_category_id as to_category_id,
    tl.type as to_entity_type,

    -- EOA DETECTION (is_wallet)
    eoa_from.address is not null as is_from_wallet,
    eoa_to.address is not null as is_to_wallet

from {{ ref("vw_evm_transactions_enriched") }} tt
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD tl
    on tt.to_address = tl.address
    and tt.chain = tl.chain
{# TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built #}
left join PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD fl
    on tt.from_address = fl.address
    and tt.chain = fl.chain
left join {{ ref("eoa_addresses") }} eoa_from
    on tt.from_address = eoa_from.address
    and tt.chain = eoa_from.chain
left join {{ ref("eoa_addresses") }} eoa_to
    on tt.to_address = eoa_to.address
    and tt.chain = eoa_to.chain
