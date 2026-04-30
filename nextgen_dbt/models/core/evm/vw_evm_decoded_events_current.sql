{{ config(
    alias="vw_decoded_events_current",
    materialized="view",
    database="GOLD",
    schema="EVM",
    group="evm_core",
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- Analyst view: decoded events with current event classifications
--
-- Joins fact_evm_decoded_events to gold_events_metadata (is_current=true)
-- for event_name, event_category, and event_type. Classifications are always
-- fresh — reclassifying an event is instant (no table rebuild needed).
--
-- No pipeline metadata (hashes, ingested_at, etc.) — use the base table for pipeline work.

select
    -- CHAIN IDENTITY
    de.chain,
    de.artemis_chain_id,
    de.vm_type,

    -- BLOCK CONTEXT
    de.block_date,
    de.block_timestamp,
    de.block_number,

    -- TRANSACTION + EVENT IDENTITY
    de.transaction_hash,
    de.transaction_index,
    de.event_index,
    de.contract_address,
    de.tx_from_address,
    de.tx_to_address,
    de.topic_0,
    de.indexed_topic_count,

    -- EVENT CLASSIFICATION (from dim — fresh on every query)
    ed.event_name,
    ed.event_category,
    ed.event_type,

    -- DECODE OUTPUT
    de.decoded_log,
    de.decoded_log_status,
    de.has_event_data

from {{ ref("fact_evm_decoded_events") }} de
inner join {{ ref("gold_events_metadata") }} ed
    on de.topic_0 = ed.topic_zero
    and de.indexed_topic_count = ed.indexed_topic_count
    and ed.is_current = true
