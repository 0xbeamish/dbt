{{ config(
    alias="token_transfers_labeled",
    materialized="view",
    database="CORE",
    schema="EVM",
    group="core",
    enabled=false
) }}

-- Current-truth labeled token transfers (VIEW)
--
-- Joins fact_evm_token_transfers to gold_address_labels (is_current=true)
-- for both FROM and TO addresses. Always reflects the latest labels
-- with zero maintenance — no retroactive updates needed.
--
-- For point-in-time label reconstruction, use vw_evm_token_transfers_asof.

select
    t.block_timestamp,
    t.block_date,
    t.block_number,
    t.transaction_hash,
    t.transaction_index,
    t.event_index,
    t.trace_index,
    t.contract_address,
    t.from_address,
    t.to_address,
    t.amount_raw,
    t.amount_native,
    t.amount_usd,
    t.price_usd,
    t.token_symbol,
    t.transfer_type,

    -- UPSTREAM FLAGS
    t.is_mint,
    t.is_burn,
    t.is_from_reserve_address,
    t.is_to_reserve_address,
    t.from_address_type,
    t.from_address_subtype,
    t.to_address_type,
    t.to_address_subtype,
    t.transfer_classification,
    t.is_supply_increase_mint,
    t.is_supply_increase_release,
    t.is_supply_decrease_burn,
    t.is_supply_decrease_deposit,

    -- FROM ADDRESS LABELS
    fl.artemis_application_id as from_application_id,
    fl.artemis_category_id as from_category_id,
    fl.artemis_sub_category_id as from_sub_category_id,
    fl.is_wallet as from_is_wallet,
    fl.name as from_label_name,
    fl.friendly_name as from_friendly_name,

    -- TO ADDRESS LABELS
    tl.artemis_application_id as to_application_id,
    tl.artemis_category_id as to_category_id,
    tl.artemis_sub_category_id as to_sub_category_id,
    tl.is_wallet as to_is_wallet,
    tl.name as to_label_name,
    tl.friendly_name as to_friendly_name,

    -- LABELED TRANSFER TYPE
    {{ classify_labeled_transfer_type(from_prefix='fl', to_prefix='tl') }} as labeled_transfer_type,

    -- METADATA
    t.event_name,
    t.artemis_chain_id,
    t.vm_type,
    t.source_system

from {{ ref("fact_evm_token_transfers") }} t
left join {{ ref("gold_address_labels") }} fl
    on lower(t.from_address) = fl.address
    and t.artemis_chain_id = fl.artemis_chain_id
    and fl.is_current = true
left join {{ ref("gold_address_labels") }} tl
    on lower(t.to_address) = tl.address
    and t.artemis_chain_id = tl.artemis_chain_id
    and tl.is_current = true
