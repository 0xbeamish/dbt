{{ config(
    alias="events_metadata",
    materialized="incremental",
    unique_key=["artemis_event_id", "observed_at"],
    incremental_strategy="merge",
    merge_exclude_columns=["artemis_event_id", "observed_at"],
    database="BRONZE",
    schema="EVENTS_METADATA",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_dimensions", false),
    snowflake_warehouse="NEXT_GEN_XL",
    group="dimensions"
) }}

-- Bronze: Type casting, surrogate key generation, classification, and snapshot timestamps
-- Classification computed here so changes feed SCD2 (attribute_hash in Silver)

{% set classification = event_classification_config() %}

select
    -- Surrogate key: hash of (topic_zero, indexed_topic_count)
    {{ dbt_utils.generate_surrogate_key(["topic_zero", "indexed_topic_count::varchar"]) }} as artemis_event_id,

    -- Business columns
    event_name,
    event_info,
    topic_zero,
    indexed_topic_count,
    source,

    -- Classification (config-driven)
    CASE event_name
        {% for name, cls in classification.items() %}
        WHEN '{{ name }}' THEN '{{ cls.event_category }}'
        {% endfor %}
        ELSE 'other'
    END as event_category,
    CASE event_name
        {% for name, cls in classification.items() %}
        WHEN '{{ name }}' THEN '{{ cls.event_type }}'
        {% endfor %}
        ELSE 'other'
    END as event_type,

    -- Metadata
    'legacy_dim_events_silver' as source_system,
    current_timestamp::timestamp_ntz as observed_at,
    current_timestamp::timestamp_ntz as change_ts
from {{ ref("raw_events_metadata") }}
