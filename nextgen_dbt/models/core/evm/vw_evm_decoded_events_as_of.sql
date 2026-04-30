{{ config(
    alias="vw_decoded_events_as_of",
    materialized="view",
    database="GOLD",
    schema="EVM",
    group="evm_core",
    snowflake_warehouse='NEXTGEN_EVM_LARGE'
) }}

-- AUDIT/TIME-TRAVEL VIEW: Decoded events with point-in-time classifications
--
-- Reconstructs what event classifications were known at a given system time.
-- Uses SCD2 temporal join to gold_events_metadata dimension.
--
-- USAGE:
--   -- Default: current classifications (equivalent to is_current=true)
--   SELECT * FROM {{ this }} WHERE block_date BETWEEN '2025-01-01' AND '2025-01-31';
--
--   -- "As of" a past system time (what was this classified as on Jan 15?):
--   SET as_of_ts = '2025-01-15 00:00:00'::timestamp_ntz;
--   SELECT * FROM {{ this }} WHERE block_date BETWEEN '2025-01-01' AND '2025-01-31';

{% set as_of_expr = "coalesce(try_to_timestamp_ntz(getvariable('as_of_ts')), current_timestamp::timestamp_ntz)" %}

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

    -- EVENT CLASSIFICATION (as of system time)
    ed.event_name,
    ed.event_category,
    ed.event_type,

    -- DECODE OUTPUT
    de.decoded_log,
    de.decoded_log_status,
    de.has_event_data,

    {{ as_of_expr }} as as_of_system_ts

from {{ ref("fact_evm_decoded_events") }} de
inner join {{ ref("gold_events_metadata") }} ed
    on de.topic_0 = ed.topic_zero
    and de.indexed_topic_count = ed.indexed_topic_count
    and ed.effective_start_ts <= {{ as_of_expr }}
    and ed.effective_end_ts > {{ as_of_expr }}
