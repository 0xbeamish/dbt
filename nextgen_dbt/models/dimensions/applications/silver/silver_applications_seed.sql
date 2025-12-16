{{ config(
    alias="silver_applications_seed",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

with bronze_source as (
    select *
    from {{ ref("bronze_applications_seed") }}
    {% if is_incremental() %}
        where observed_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),
with_hash as (
    select
        *,
        md5(
            concat_ws(
                '|',
                coalesce(application_id, ''),
                coalesce(category_code, ''),
                coalesce(sub_category_code, ''),
                coalesce(legacy_artemis_id, ''),
                coalesce(coingecko_id, ''),
                coalesce(cast(ecosystem_id as varchar), ''),
                coalesce(cast(defillama_protocol_id as varchar), ''),
                coalesce(cast(is_visible as varchar), ''),
                coalesce(token_symbol, ''),
                coalesce(icon_url, ''),
                coalesce(app_name, ''),
                coalesce(description, ''),
                coalesce(website_url, ''),
                coalesce(github_url, ''),
                coalesce(x_handle, ''),
                coalesce(discord_handle, ''),
                coalesce(developer_org, ''),
                coalesce(developer_contact_email, ''),
                coalesce(developer_contact_x, ''),
                coalesce(last_updated_by, '')
            )
        ) as attribute_hash,
        md5(
            concat_ws(
                '|',
                coalesce(application_id, ''),
                coalesce(to_char(observed_at, 'YYYY-MM-DDTHH24:MI:SS.FF6'), ''),
                source_system,
                md5(concat_ws('|', coalesce(application_id, ''), coalesce(category_code, '')))
            )
        ) as change_id,
        observed_at as change_ts
    from bronze_source
),
change_detection as (
    select
        *,
        lag(attribute_hash) over (
            partition by application_id
            order by change_ts, source_rank
        ) as previous_hash
    from with_hash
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
            partition by application_id
            order by change_ts, source_rank
        ) as next_change_ts
    from actual_changes
)

select
    change_id,
    {{ dbt_utils.generate_surrogate_key([
        "application_id",
        "change_ts",
        "attribute_hash",
        "source_rank"
    ]) }} as application_sk,
    application_id,
    category_code,
    sub_category_code,
    legacy_artemis_id,
    coingecko_id,
    ecosystem_id,
    defillama_protocol_id,
    is_visible,
    token_symbol,
    icon_url,
    app_name,
    description,
    website_url,
    github_url,
    x_handle,
    discord_handle,
    developer_org,
    developer_contact_email,
    developer_contact_x,
    last_updated_by,
    change_ts as effective_start_ts,
    coalesce(
        next_change_ts - interval '0.001 seconds',
        to_timestamp_ntz('9999-12-31')
    ) as effective_end_ts,
    next_change_ts is null as is_current,
    source_system,
    source_rank,
    observed_at as ingested_at,
    attribute_hash
from scd_windowing

