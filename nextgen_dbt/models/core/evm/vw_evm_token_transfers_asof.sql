{{ config(
    alias="token_transfers_asof",
    materialized="view",
    database="CORE",
    schema="EVM",
    group="core",
    enabled=false
) }}

-- AUDIT/TIME-TRAVEL VIEW: Labeled transfers at any past system time
--
-- Reconstructs what labels were known at a given point in system time.
-- Uses temporal join to gold_address_labels SCD2 dimension.
--
-- USAGE:
--   -- Default: current labels (equivalent to is_current=true)
--   SELECT * FROM {{ this }} WHERE block_date BETWEEN '2025-01-01' AND '2025-01-31';
--
--   -- "As of" a past system time (what did we know on Jan 15?):
--   SET as_of_ts = '2025-01-15 00:00:00'::timestamp_ntz;
--   SELECT * FROM {{ this }} WHERE block_date BETWEEN '2025-01-01' AND '2025-01-31';

{% set as_of_expr = "coalesce(try_to_timestamp_ntz(getvariable('as_of_ts')), current_timestamp::timestamp_ntz)" %}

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

    -- FROM ADDRESS LABELS (as of system time)
    fl.artemis_application_id as from_application_id,
    fl.artemis_category_id as from_category_id,
    fl.artemis_sub_category_id as from_sub_category_id,
    fl.is_wallet as from_is_wallet,
    fl.name as from_label_name,
    fl.friendly_name as from_friendly_name,

    -- TO ADDRESS LABELS (as of system time)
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
    t.source_system,

    {{ as_of_expr }} as as_of_system_ts

from {{ ref("fact_evm_token_transfers") }} t
left join {{ ref("gold_address_labels") }} fl
    on lower(t.from_address) = fl.address
    and t.artemis_chain_id = fl.artemis_chain_id
    and fl.effective_start_ts <= {{ as_of_expr }}
    and fl.effective_end_ts > {{ as_of_expr }}
left join {{ ref("gold_address_labels") }} tl
    on lower(t.to_address) = tl.address
    and t.artemis_chain_id = tl.artemis_chain_id
    and tl.effective_start_ts <= {{ as_of_expr }}
    and tl.effective_end_ts > {{ as_of_expr }}
