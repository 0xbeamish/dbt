{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="protocols",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="SILVER",
    schema="PROTOCOLS_METADATA",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_protocols", false),
    snowflake_warehouse="NEXT_GEN_XL"
) }}

-- Type 2 Slowly Changing Dimension (SCD) for protocols from seed source
-- Tracks historical changes to protocol metadata with effective_start_ts and effective_end_ts
--
-- SCD2 INCREMENTAL LOGIC:
-- When processing incrementally, we need to:
-- 1. Pull existing rows from Silver table (to update their effective_end_ts)
-- 2. Union with new rows from Bronze
-- 3. Recompute effective_end_ts for ALL rows based on complete timeline
-- This ensures previous versions are properly closed when new versions are created

with bronze_source as (
    select *
    from {{ ref("bronze_protocols") }}
    {% if is_incremental() %}
        where observed_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),
-- For incremental runs, pull existing rows from Silver table to update their effective_end_ts
existing_rows as (
    {% if is_incremental() %}
        select
            protocol_code,
            artemis_protocol_id,
            protocol_name,
            protocol_name_clean,
            aliases,
            protocol_type,
            category_code,
            subcategory_code,
            coingecko_id,
            ecosystem_id,
            defillama_protocol_id,
            is_visible,
            token_symbol,
            icon_url,
            description,
            website_url,
            github_url,
            x_handle,
            discord_handle,
            developer_org,
            developer_contact_email,
            developer_contact_x,
            updated_by,
            metadata_json,
            -- Fix B-2 retire-flag columns (Chris ratify msg 2756).
            is_active,
            deprecated_date,
            effective_start_ts as change_ts,
            source_system,
            ingested_at as observed_at,
            change_id,
            attribute_hash
        from {{ this }}
    {% else %}
        select
            null::varchar as protocol_code,
            null::varchar as artemis_protocol_id,
            null::varchar as protocol_name,
            null::varchar as protocol_name_clean,
            null::variant as aliases,
            null::varchar as protocol_type,
            null::varchar as category_code,
            null::varchar as subcategory_code,
            null::varchar as coingecko_id,
            null::number as ecosystem_id,
            null::number as defillama_protocol_id,
            null::boolean as is_visible,
            null::varchar as token_symbol,
            null::varchar as icon_url,
            null::varchar as description,
            null::varchar as website_url,
            null::varchar as github_url,
            null::varchar as x_handle,
            null::varchar as discord_handle,
            null::varchar as developer_org,
            null::varchar as developer_contact_email,
            null::varchar as developer_contact_x,
            null::varchar as updated_by,
            null::variant as metadata_json,
            -- Fix B-2 retire-flag columns (Chris ratify msg 2756).
            null::boolean as is_active,
            null::date as deprecated_date,
            null::timestamp_ntz as change_ts,
            null::varchar as source_system,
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
                coalesce(protocol_name, ''),
                coalesce(protocol_name_clean, ''),
                coalesce(to_json(aliases)::varchar, ''),
                coalesce(protocol_type, ''),
                coalesce(category_code, ''),
                coalesce(subcategory_code, ''),
                coalesce(coingecko_id, ''),
                coalesce(cast(ecosystem_id as varchar), ''),
                coalesce(cast(defillama_protocol_id as varchar), ''),
                coalesce(cast(is_visible as varchar), ''),
                coalesce(token_symbol, ''),
                coalesce(icon_url, ''),
                coalesce(description, ''),
                coalesce(website_url, ''),
                coalesce(github_url, ''),
                coalesce(x_handle, ''),
                coalesce(discord_handle, ''),
                coalesce(developer_org, ''),
                coalesce(developer_contact_email, ''),
                coalesce(developer_contact_x, ''),
                -- NOTE: updated_by excluded from hash (audit metadata, not business data)
                coalesce(to_json(metadata_json)::varchar, ''),
                -- Fix B-2 retire-flag columns hashed so retire-event SCD2 versions land.
                coalesce(cast(is_active as varchar), ''),
                coalesce(to_char(deprecated_date, 'YYYY-MM-DD'), '')
            )
        ) as attribute_hash,
        {{ dbt_utils.generate_surrogate_key([
            "artemis_protocol_id",
            "change_ts",
            "source_system"
        ]) }} as change_id,
        protocol_code,
        artemis_protocol_id,
        protocol_name,
        protocol_name_clean,
        aliases,
        protocol_type,
        category_code,
        subcategory_code,
        coingecko_id,
        ecosystem_id,
        defillama_protocol_id,
        is_visible,
        token_symbol,
        icon_url,
        description,
        website_url,
        github_url,
        x_handle,
        discord_handle,
        developer_org,
        developer_contact_email,
        developer_contact_x,
        updated_by,
        metadata_json,
        is_active,
        deprecated_date,
        change_ts,
        source_system,
        observed_at
    from bronze_source
),
-- Union existing and new rows for complete timeline
all_rows as (
    select
        protocol_code,
        artemis_protocol_id,
        protocol_name,
        protocol_name_clean,
        aliases,
        protocol_type,
        category_code,
        subcategory_code,
        coingecko_id,
        ecosystem_id,
        defillama_protocol_id,
        is_visible,
        token_symbol,
        icon_url,
        description,
        website_url,
        github_url,
        x_handle,
        discord_handle,
        developer_org,
        developer_contact_email,
        developer_contact_x,
        updated_by,
        metadata_json,
        is_active,
        deprecated_date,
        change_ts,
        source_system,
        observed_at,
        change_id,
        attribute_hash
    from existing_rows

    union all

    select
        protocol_code,
        artemis_protocol_id,
        protocol_name,
        protocol_name_clean,
        aliases,
        protocol_type,
        category_code,
        subcategory_code,
        coingecko_id,
        ecosystem_id,
        defillama_protocol_id,
        is_visible,
        token_symbol,
        icon_url,
        description,
        website_url,
        github_url,
        x_handle,
        discord_handle,
        developer_org,
        developer_contact_email,
        developer_contact_x,
        updated_by,
        metadata_json,
        is_active,
        deprecated_date,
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
            partition by artemis_protocol_id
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
            partition by artemis_protocol_id
            order by change_ts asc, attribute_hash asc
        ) as next_change_ts
    from actual_changes
)

select
    -- Immutable identifier: Surrogate key for PK/FK relationships (constant across SCD2 versions)
    artemis_protocol_id,
    protocol_code,
    protocol_name,
    protocol_name_clean,
    aliases,
    protocol_type,
    category_code,
    subcategory_code,
    coingecko_id,
    ecosystem_id,
    defillama_protocol_id,
    is_visible,
    token_symbol,
    icon_url,
    description,
    website_url,
    github_url,
    x_handle,
    discord_handle,
    developer_org,
    developer_contact_email,
    developer_contact_x,
    updated_by,
    metadata_json,
    -- Fix B-2 retire-flag columns (Chris ratify msg 2756).
    is_active,
    deprecated_date,
    change_ts as effective_start_ts,
    coalesce(
        next_change_ts - interval '0.001 seconds',
        to_timestamp_ntz('9999-12-31')
    ) as effective_end_ts,
    -- Fix B-2 retire-flag wiring (Chris ratify msg 2727; predicate per msg 2675).
    -- is_current = TRUE requires BOTH:
    --   (a) SCD2 "latest version of this NK" — no successor row exists (next_change_ts is null).
    --   (b) Retire predicate not tripped — is_active=TRUE AND (deprecated_date IS NULL
    --       OR deprecated_date > current_date). EXCLUSIVE cutoff: is_current flips to FALSE
    --       at midnight UTC of the deprecated_date.
    -- Retired rows ARE still emitted in silver (audit-trail intact per the canonical
    -- principle stack in `nextgen_dbt/models/dimensions/CLAUDE.md`); only is_current
    -- flips to FALSE. Mirrors the silver_protocol_contracts.sql pattern from PR #4423.
    -- coalesce(is_active, TRUE) defensively treats NULL as active.
    (
        next_change_ts is null
        and coalesce(is_active, TRUE) = TRUE
        and (deprecated_date is null or deprecated_date > current_date)
    ) as is_current,
    source_system,
    observed_at as ingested_at,
    change_id,
    {{ dbt_utils.generate_surrogate_key([
        "protocol_code",
        "change_ts",
        "attribute_hash"
    ]) }} as protocol_sk,
    attribute_hash
from scd_windowing

