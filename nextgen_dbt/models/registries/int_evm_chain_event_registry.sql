{{ config(
    materialized='table',
    cluster_by=['artemis_chain_id'],
    snowflake_warehouse="NEXT_GEN_XL",
    database="CORE",
    schema="REGISTRIES",
    alias="evm_chain_event_registry",
    tags=["registry", "protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_registries", false),
    group="registries"
) }}

-- Permanent registry of all chain+event combinations ever PROCESSED (decoded)
-- Used by fact_evm_decoded_events to detect truly new chains/events vs rare existing ones
--
-- UPDATE STRATEGY (two mechanisms work together):
--   1. Post-hook (update_evm_chain_event_registry macro): Fast incremental updates after each
--      decoded_events run. Uses additive logic for occurrence_count (efficient but may drift
--      after full refresh of decoded_events).
--   2. Model rebuild (this file): Periodic full refresh resets all values to ground truth.
--      Run with: dbt run -s int_evm_chain_event_registry --vars '{"allow_full_refresh_registries": true}'
--
-- MAINTENANCE: Schedule periodic rebuilds (weekly/monthly) if accurate occurrence_count matters.
-- The post-hook handles day-to-day updates; the model rebuild corrects any drift.
--
-- Note: Post-hook duplicates the SELECT logic below - if changing, update both places
-- TODO: Move to orchestration-level management to eliminate duplication
--
-- Hardcoded reference breaks dbt circular dependency (decoded_events refs this registry)
-- Protected against decoded_events not existing (returns empty table with schema)

{# Check if decoded_events table exists at compile time #}
{% set table_exists_query %}
    SELECT COUNT(*) as cnt
    FROM CORE.INFORMATION_SCHEMA.TABLES
    WHERE TABLE_SCHEMA = 'EVM' AND TABLE_NAME = 'DECODED_EVENTS'
{% endset %}

{% if execute %}
    {% set result = run_query(table_exists_query) %}
    {% set table_exists = result.columns[0].values()[0] > 0 %}
{% else %}
    {% set table_exists = true %}
{% endif %}

{% if table_exists %}
select
    artemis_chain_id,
    chain,
    topic_0,
    indexed_topic_count,
    min(block_date) as first_seen_at,
    max(block_date) as last_seen_at,
    count(*) as occurrence_count,
    max(processed_at) as last_processed_at
from CORE.EVM.decoded_events  -- Hardcoded to break dbt ref cycle
group by 1, 2, 3, 4
{% else %}
-- decoded_events table doesn't exist yet - return empty table with schema
-- Run fact_evm_decoded_events first to populate, then re-run this model
select
    null::varchar as artemis_chain_id,
    null::varchar as chain,
    null::varchar as topic_0,
    null::number as indexed_topic_count,
    null::date as first_seen_at,
    null::date as last_seen_at,
    null::number as occurrence_count,
    null::timestamp as last_processed_at
where false
{% endif %}
