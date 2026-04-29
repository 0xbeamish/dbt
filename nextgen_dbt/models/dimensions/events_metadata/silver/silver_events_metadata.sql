{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="events_metadata",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="SILVER",
    schema="EVENTS_METADATA",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_events_metadata", false),
    snowflake_warehouse="NEXT_GEN_XL"
) }}

-- SCD Type 2 for event metadata (event signatures from ABIs)
-- effective_start_ts = registered_at (when event was first observed in dimension)
-- Protected by SCD2 immutability: old versions never modified, only new versions appended
-- event_category/event_type/event_subtype included in attribute_hash → reclassifications create new SCD2 versions

with bronze_source as (
    select *
    from {{ ref("bronze_events_metadata") }}
    {% if is_incremental() %}
        where observed_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),

existing_rows as (
    {% if is_incremental() %}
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
            effective_start_ts as change_ts,
            source_system,
            ingested_at as observed_at,
            change_id,
            attribute_hash
        from {{ this }}
    {% else %}
        select
            null::varchar as artemis_event_id,
            null::varchar as event_name,
            null::variant as event_info,
            null::varchar as topic_zero,
            null::number as indexed_topic_count,
            null::varchar as source,
            null::varchar as event_category,
            null::varchar as event_type,
            null::varchar as event_subtype,
            null::timestamp_ntz as change_ts,
            null::varchar as source_system,
            null::timestamp_ntz as observed_at,
            null::varchar as change_id,
            null::varchar as attribute_hash
        where false
    {% endif %}
),

new_rows_with_hash as (
    select
        md5(
            concat_ws(
                '|',
                coalesce(event_name, ''),
                coalesce(event_info::varchar, ''),
                coalesce(topic_zero, ''),
                coalesce(indexed_topic_count::varchar, ''),
                coalesce(source, ''),
                coalesce(event_category, ''),
                coalesce(event_type, ''),
                coalesce(event_subtype, '')
            )
        ) as attribute_hash,
        {{ dbt_utils.generate_surrogate_key([
            "artemis_event_id",
            "change_ts",
            "source_system"
        ]) }} as change_id,
        artemis_event_id,
        event_name,
        event_info,
        topic_zero,
        indexed_topic_count,
        source,
        event_category,
        event_type,
        event_subtype,
        change_ts,
        source_system,
        observed_at
    from bronze_source
),

all_rows as (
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
        change_ts,
        source_system,
        observed_at,
        change_id,
        attribute_hash
    from existing_rows

    union all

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
        change_ts,
        source_system,
        observed_at,
        change_id,
        attribute_hash
    from new_rows_with_hash
),

change_detection as (
    select
        *,
        lag(attribute_hash) over (
            partition by artemis_event_id
            order by change_ts
        ) as previous_hash
    from all_rows
),

actual_changes as (
    select *
    from change_detection
    where previous_hash is null or attribute_hash <> previous_hash
),

scd_windowing as (
    select
        *,
        lead(change_ts) over (
            partition by artemis_event_id
            order by change_ts
        ) as next_change_ts
    from actual_changes
)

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
    change_ts as effective_start_ts,
    coalesce(
        next_change_ts - interval '0.001 seconds',
        to_timestamp_ntz('9999-12-31')
    ) as effective_end_ts,
    next_change_ts is null as is_current,
    source_system,
    observed_at as ingested_at,
    change_id,
    {{ dbt_utils.generate_surrogate_key([
        "artemis_event_id",
        "change_ts",
        "attribute_hash"
    ]) }} as event_metadata_sk,
    attribute_hash
from scd_windowing
