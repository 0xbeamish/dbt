{{ config(
    alias="events_metadata",
    materialized="view",
    database="RAW",
    schema="EVENTS_METADATA",
    snowflake_warehouse='COMMON'
) }}

-- Raw passthrough from legacy dim_events_silver
-- When source changes (e.g., Snowpipe/API), only this file needs updating

select
    event_name,
    event_info,
    topic_zero,
    indexed_topic_count,
    source
from {{ source("DECODING", "dim_events_silver") }}
