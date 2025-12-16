{{ config(
    alias="bronze_applications_manual",
    materialized="incremental",
    unique_key=["application_id", "change_ts"],
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

with manual_source as (
    select *
    from {{ ref("raw_applications_manual") }}
    where ARTEMIS_APPLICATION_ID is not null
      and LAST_UPDATED_TIMESTAMP is not null
      and ARTEMIS_APPLICATION_ID <> 'test123'
)

select
    lower(nullif(ARTEMIS_APPLICATION_ID, '')) as application_id,
    nullif(ARTEMIS_CATEGORY_ID, '') as category_code,
    nullif(ARTEMIS_SUB_CATEGORY_ID, '') as sub_category_code,
    nullif(ARTEMIS_ID, '') as legacy_artemis_id,
    nullif(COINGECKO_ID, '') as coingecko_id,
    try_to_number(nullif(trim(ECOSYSTEM_ID), '')) as ecosystem_id,
    try_to_number(nullif(trim(DEFILLAMA_PROTOCOL_ID), '')) as defillama_protocol_id,
    case
        when upper(coalesce(VISIBILITY, '')) = 'TRUE' then true
        when upper(coalesce(VISIBILITY, '')) = 'FALSE' then false
        else null
    end as is_visible,
    nullif(SYMBOL, '') as token_symbol,
    nullif(ICON, '') as icon_url,
    nullif(APP_NAME, '') as app_name,
    nullif(DESCRIPTION, '') as description,
    nullif(WEBSITE_URL, '') as website_url,
    nullif(GITHUB_URL, '') as github_url,
    nullif(X_HANDLE, '') as x_handle,
    nullif(DISCORD_HANDLE, '') as discord_handle,
    nullif(DEVELOPER_NAME, '') as developer_org,
    nullif(DEVELOPER_EMAIL, '') as developer_contact_email,
    nullif(DEVELOPER_X_HANDLE, '') as developer_contact_x,
    nullif(LAST_UPDATED_BY, '') as last_updated_by,
    coalesce(LAST_UPDATED_TIMESTAMP::timestamp_ntz, '1970-01-01'::timestamp_ntz) as change_ts,
    'manual_frontend' as source_system,
    1 as source_rank,
    current_timestamp::timestamp_ntz as ingested_at
from manual_source

