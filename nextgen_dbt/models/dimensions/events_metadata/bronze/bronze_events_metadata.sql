{{ config(
    alias="events_metadata",
    materialized="incremental",
    unique_key=["artemis_event_id", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="EVENTS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL",
    group="dimensions"
) }}

-- Bronze: Type casting, surrogate key generation, and snapshot timestamps
-- Follows bronze_protocols pattern

select
    -- Surrogate key: hash of (topic_zero, indexed_topic_count)
    {{ dbt_utils.generate_surrogate_key(["topic_zero", "indexed_topic_count::varchar"]) }} as artemis_event_id,

    -- Business columns
    event_name,
    event_info,
    topic_zero,
    indexed_topic_count,
    source,

    -- Metadata
    'legacy_dim_events_silver' as source_system,
    current_timestamp::timestamp_ntz as observed_at,
    current_timestamp::timestamp_ntz as change_ts
from {{ ref("raw_events_metadata") }}
