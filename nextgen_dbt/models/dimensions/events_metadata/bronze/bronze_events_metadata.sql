-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="events_metadata",
    materialized="incremental",
    unique_key=["artemis_event_id", "observed_at"],
    incremental_strategy="merge",
    merge_exclude_columns=["artemis_event_id", "observed_at"],
    database="BRONZE",
    schema="EVENTS_METADATA",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_events_metadata", false),
    snowflake_warehouse="NEXT_GEN_XL"
) }}

-- Bronze: Type casting, surrogate key generation, classification, and snapshot timestamps
-- Classification is two-tier: signature-level overrides (checked first) then event_name blanket rules.
-- event_subtype is set only when the signature itself determines semantics (e.g., Issue = mint).

{% set config = event_classification_config() %}
{% set by_name = config.by_event_name %}
{% set by_sig = config.by_signature %}

select
    -- Surrogate key: hash of (topic_zero, indexed_topic_count)
    {{ dbt_utils.generate_surrogate_key(["topic_zero", "indexed_topic_count::varchar"]) }} as artemis_event_id,

    -- Business columns
    event_name,
    event_info,
    topic_zero,
    indexed_topic_count,
    source,

    -- Classification (two-tier: signature overrides first, then event_name blanket)
    CASE
        {% for sig in by_sig %}
        WHEN topic_zero = '{{ sig.topic_zero }}' AND indexed_topic_count = {{ sig.indexed_topic_count }}
            THEN '{{ sig.event_category }}'
        {% endfor %}
        {% for name, cls in by_name.items() %}
        WHEN event_name = '{{ name }}' THEN '{{ cls.event_category }}'
        {% endfor %}
        ELSE 'other'
    END as event_category,

    CASE
        {% for sig in by_sig %}
        WHEN topic_zero = '{{ sig.topic_zero }}' AND indexed_topic_count = {{ sig.indexed_topic_count }}
            THEN '{{ sig.event_type }}'
        {% endfor %}
        {% for name, cls in by_name.items() %}
        WHEN event_name = '{{ name }}' THEN '{{ cls.event_type }}'
        {% endfor %}
        ELSE 'other'
    END as event_type,

    CASE
        {% for sig in by_sig %}
        {% if sig.event_subtype is not none %}
        WHEN topic_zero = '{{ sig.topic_zero }}' AND indexed_topic_count = {{ sig.indexed_topic_count }}
            THEN '{{ sig.event_subtype }}'
        {% endif %}
        {% endfor %}
        {% for name, cls in by_name.items() %}
        {% if cls.event_subtype is not none %}
        WHEN event_name = '{{ name }}' THEN '{{ cls.event_subtype }}'
        {% endif %}
        {% endfor %}
        ELSE NULL
    END as event_subtype,

    -- Metadata
    'legacy_dim_events_silver' as source_system,
    current_timestamp::timestamp_ntz as observed_at,
    current_timestamp::timestamp_ntz as change_ts
from {{ ref("raw_events_metadata") }}
