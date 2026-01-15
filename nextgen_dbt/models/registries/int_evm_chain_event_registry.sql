{{ config(
    materialized='incremental',
    incremental_strategy='merge',
    unique_key=['artemis_chain_id', 'topic_0', 'indexed_topic_count'],
    merge_exclude_columns=['first_seen_at'],
    cluster_by=['artemis_chain_id'],
    snowflake_warehouse="NEXT_GEN_XL",
    database="CORE",
    schema="REGISTRIES",
    alias="evm_chain_event_registry",
    tags=["registry", "protect_from_full_refresh_registry"],
    full_refresh=var("allow_full_refresh_registry", false)
) }}

/*
PERSISTENT CHAIN EVENT REGISTRY
===============================

Purpose:
    Track all event types (topic_0 + indexed_topic_count) ever seen per chain.
    This prevents the "time-bomb" where rare events incorrectly trigger full historical loads.

Critical Design Decision:
    This registry is APPEND-ONLY and NEVER uses lookback windows.
    Unlike downstream_hashes (which only sees last N days), this table maintains
    a permanent record of every event combination seen across all time.

Why This Matters:
    Without this registry, rare events (e.g., monthly liquidations) that don't occur
    within the lookback_days window will be classified as "NEW" events, triggering
    expensive full historical loads of billions of rows.

Usage:
    - fact_evm_decoded_events queries this table to determine:
      * Is this chain new? (no entries in registry)
      * Is this event type new for this chain? (not in registry)
    - Registry updates incrementally with new event types as they appear

Typical Size:
    ~10K-50K rows (orders of magnitude smaller than fact tables)
    - 20 chains × ~500 event types = ~10K rows steady state
    - Grows slowly (~10-50 new event types per week)

Update Frequency:
    - Only when truly NEW event types appear in upstream
    - NOT on every run (most runs add 0 rows)

Monitoring:
    SELECT
        date_trunc('week', last_processed_at) as week,
        count(*) as total_events,
        count(*) - lag(count(*)) over (order by week) as new_this_week
    FROM {{ this }}
    GROUP BY 1
    ORDER BY 1 DESC;

    Alert if: >100 new event types in one week (suggests dim_events_silver mass update)
*/

-- Source from base events (not decoded) for maximum coverage
-- This ensures we capture ALL event types, even those not yet in dim_events_silver
select
    artemis_chain_id,
    topic_0,
    array_size(topics) - 1 as indexed_topic_count,
    min(block_date) as first_seen_at,
    max(block_date) as last_seen_at,
    count(*) as occurrence_count,
    max(ingested_at) as last_processed_at
from {{ ref('fact_evm_events') }}
{% if is_incremental() %}
where ingested_at > (select coalesce(max(last_processed_at), '1900-01-01'::timestamp) from {{ this }})
{% endif %}
group by 1, 2, 3
