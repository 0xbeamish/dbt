{{ config(
    alias="events",
    materialized="view",
    database="GOLD",
    schema="EVENTS_METADATA",
    group="dimensions"
) }}

-- Gold layer: Published view of events metadata dimension
-- Column ordering: immutable_id -> natural_keys -> business_columns -> scd_fields -> metadata -> technical

select
    artemis_event_id,
    event_name,
    event_info,
    topic_zero,
    indexed_topic_count,
    source,

    -- Business flags (derived from event_name at query time — no backfill needed if definitions change)
    event_name in ('Transfer', 'Issue', 'Redeem') as is_token_transfer,
    event_name in ('Approval', 'ApprovalForAll') as is_approval,
    event_name = 'Swap' as is_swap,

    effective_start_ts,
    effective_end_ts,
    is_current,
    source_system,
    ingested_at,
    change_id,
    event_metadata_sk,
    attribute_hash
from {{ ref("silver_events_metadata") }}
