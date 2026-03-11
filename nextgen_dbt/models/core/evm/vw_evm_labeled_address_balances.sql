{{ config(
    alias="labeled_address_balances",
    materialized="view",
    database="CORE",
    schema="EVM",
    group="core",
    enabled=false
) }}

-- VIEW: Address balances with current labels applied (retroactive)
--
-- Joins agg_evm_address_balances to gold_address_labels (is_current=true).
-- An address is always labeled with its latest known label across all history.
--
-- For point-in-time label queries, join to gold_address_labels SCD2 directly.

select
    b.block_date,
    b.block_number,
    b.contract_address,
    b.address,
    b.artemis_chain_id,
    b.vm_type,

    -- BALANCES
    b.balance_raw,
    b.balance_native,
    b.balance_usd,

    -- ADDRESS CLASSIFICATION (from upstream Tier 2: protocol_contracts)
    b.address_type,
    b.address_subtype,
    b.is_reserve_for_this_token,
    b.balance_circulating_native,
    b.balance_circulating_usd,

    -- ADDRESS LABELS (from gold_address_labels)
    al.artemis_application_id,
    al.artemis_category_id,
    al.artemis_sub_category_id,
    al.is_wallet,
    al.name as label_name,
    al.friendly_name as label_friendly_name,

    -- UTILITY
    b.address_prefix

from {{ ref("agg_evm_address_balances") }} b
left join {{ ref("gold_address_labels") }} al
    on lower(b.address) = al.address
    and b.artemis_chain_id = al.artemis_chain_id
    and al.is_current = true
