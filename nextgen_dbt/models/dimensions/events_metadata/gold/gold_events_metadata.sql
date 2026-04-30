{{ config(
    alias="events",
    materialized="view",
    database="GOLD",
    schema="EVENTS_METADATA",
    snowflake_warehouse='COMMON'
) }}

-- Gold layer: Published view of events metadata dimension
-- Column ordering: immutable_id -> natural_keys -> business_columns -> classification -> scd_fields -> metadata -> technical

select
    artemis_event_id,
    event_name,
    event_info,
    topic_zero,
    indexed_topic_count,
    source,
    event_category,
    event_type,
    event_subtype,
    effective_start_ts,
    effective_end_ts,
    is_current,
    source_system,
    ingested_at,
    change_id,
    event_metadata_sk,
    attribute_hash
from {{ ref("silver_events_metadata") }}
