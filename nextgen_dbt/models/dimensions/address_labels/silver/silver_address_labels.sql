{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="address_labels",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="SILVER",
    schema="ADDRESS_LABELS",
    snowflake_warehouse="NEXT_GEN_XL",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_address_labels", false)
) }}

-- Type 2 Slowly Changing Dimension (SCD) for address labels
-- Tracks historical changes to label metadata with effective_start_ts and effective_end_ts
--
-- SCD2 SEMANTICS:
-- effective_start_ts/effective_end_ts tracks SYSTEM TIME — when we learned/recorded the label.
-- It does NOT represent when the label was "valid in reality."
-- An address is always what it is; we just discover it at different times.
--
-- Default query: WHERE is_current = true → latest known truth, retroactive
-- "As of" query: WHERE effective_start_ts <= @system_timestamp → what we knew at a past point
--
-- SCD2 INCREMENTAL LOGIC:
-- 1. Pull existing rows from Silver table (to update their effective_end_ts)
-- 2. Union with new rows from Bronze
-- 3. Recompute effective_end_ts for ALL rows based on complete timeline

with bronze_source as (
    select *
    from {{ ref("bronze_address_labels") }}
    {% if is_incremental() %}
        where observed_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),

-- For incremental runs, pull existing rows to update their effective_end_ts
existing_rows as (
    {% if is_incremental() %}
        select
            artemis_address_label_id,
            artemis_chain_id,
            chain,
            vm_type,
            address,
            artemis_application_id,
            artemis_category_id,
            artemis_sub_category_id,
            is_wallet,
            name,
            friendly_name,
            icon,
            source_system,
            source_priority,
            effective_start_ts as change_ts,
            ingested_at as observed_at,
            change_id,
            attribute_hash
        from {{ this }}
    {% else %}
        select
            null::varchar as artemis_address_label_id,
            null::varchar as artemis_chain_id,
            null::varchar as chain,
            null::varchar as vm_type,
            null::varchar as address,
            null::varchar as artemis_application_id,
            null::varchar as artemis_category_id,
            null::varchar as artemis_sub_category_id,
            null::boolean as is_wallet,
            null::varchar as name,
            null::varchar as friendly_name,
            null::varchar as icon,
            null::varchar as source_system,
            null::number as source_priority,
            null::timestamp_ntz as change_ts,
            null::timestamp_ntz as observed_at,
            null::varchar as change_id,
            null::varchar as attribute_hash
        where false
    {% endif %}
),

-- Prepare new rows from Bronze with hash computation
new_rows_with_hash as (
    select
        md5(
            concat_ws(
                '|',
                coalesce(artemis_application_id, ''),
                coalesce(artemis_category_id, ''),
                coalesce(artemis_sub_category_id, ''),
                coalesce(cast(is_wallet as varchar), ''),
                coalesce(name, ''),
                coalesce(friendly_name, ''),
                coalesce(icon, ''),
                coalesce(source_system, '')
            )
        ) as attribute_hash,
        {{ dbt_utils.generate_surrogate_key([
            "artemis_address_label_id",
            "change_ts",
            "source_system"
        ]) }} as change_id,
        artemis_address_label_id,
        artemis_chain_id,
        chain,
        vm_type,
        address,
        artemis_application_id,
        artemis_category_id,
        artemis_sub_category_id,
        is_wallet,
        name,
        friendly_name,
        icon,
        source_system,
        source_priority,
        change_ts,
        observed_at
    from bronze_source
),

-- Union existing and new rows for complete timeline
all_rows as (
    select
        artemis_address_label_id,
        artemis_chain_id,
        chain,
        vm_type,
        address,
        artemis_application_id,
        artemis_category_id,
        artemis_sub_category_id,
        is_wallet,
        name,
        friendly_name,
        icon,
        source_system,
        source_priority,
        change_ts,
        observed_at,
        change_id,
        attribute_hash
    from existing_rows

    union all

    select
        artemis_address_label_id,
        artemis_chain_id,
        chain,
        vm_type,
        address,
        artemis_application_id,
        artemis_category_id,
        artemis_sub_category_id,
        is_wallet,
        name,
        friendly_name,
        icon,
        source_system,
        source_priority,
        change_ts,
        observed_at,
        change_id,
        attribute_hash
    from new_rows_with_hash
),

change_detection as (
    select
        *,
        lag(attribute_hash) over (
            partition by artemis_address_label_id
            order by change_ts asc, attribute_hash asc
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
            partition by artemis_address_label_id
            order by change_ts asc, attribute_hash asc
        ) as next_change_ts
    from actual_changes
)

select
    -- ============================================================================
    -- IMMUTABLE SURROGATE KEY
    -- ============================================================================
    artemis_address_label_id,

    -- ============================================================================
    -- CHAIN DIMENSION
    -- ============================================================================
    artemis_chain_id,
    chain,
    vm_type,

    -- ============================================================================
    -- ADDRESS NATURAL KEY
    -- ============================================================================
    address,

    -- ============================================================================
    -- LABEL ATTRIBUTES (changes to these trigger new SCD2 versions)
    -- ============================================================================
    artemis_application_id,
    artemis_category_id,
    artemis_sub_category_id,
    is_wallet,
    name,
    friendly_name,
    icon,

    -- ============================================================================
    -- SCD TYPE 2 FIELDS (tracks system knowledge time)
    -- ============================================================================
    change_ts as effective_start_ts,
    coalesce(
        next_change_ts - interval '0.001 seconds',
        to_timestamp_ntz('9999-12-31')
    ) as effective_end_ts,
    next_change_ts is null as is_current,

    -- ============================================================================
    -- AUDIT METADATA
    -- ============================================================================
    source_system,
    source_priority,
    observed_at as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,

    -- ============================================================================
    -- TECHNICAL FIELDS
    -- ============================================================================
    change_id,
    {{ dbt_utils.generate_surrogate_key([
        "artemis_address_label_id",
        "change_ts",
        "attribute_hash"
    ]) }} as address_label_sk,
    attribute_hash
from scd_windowing
