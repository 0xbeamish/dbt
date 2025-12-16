{{ config(
    alias="bronze_applications_seed",
    materialized="incremental",
    unique_key=["application_id", "observed_at"],
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

with source_seed as (
    select *
    from {{ ref("raw_applications_seed") }}
)

select
    lower(nullif(artemis_application_id, '')) as application_id,
    nullif(artemis_category_id, '') as category_code,
    nullif(artemis_sub_category_id, '') as sub_category_code,
    nullif(artemis_id, '') as legacy_artemis_id,
    nullif(coingecko_id, '') as coingecko_id,
    try_to_number(nullif(trim(ecosystem_id), '')) as ecosystem_id,
    try_to_number(nullif(trim(defillama_protocol_id), '')) as defillama_protocol_id,
    case
        when upper(coalesce(visibility, 'TRUE')) = 'TRUE' then true
        when upper(visibility) = 'FALSE' then false
        else null
    end as is_visible,
    nullif(symbol, '') as token_symbol,
    nullif(icon, '') as icon_url,
    nullif(app_name, '') as app_name,
    nullif(description, '') as description,
    nullif(website_url, '') as website_url,
    nullif(github_url, '') as github_url,
    nullif(x_handle, '') as x_handle,
    nullif(discord_handle, '') as discord_handle,
    nullif(developer_name, '') as developer_org,
    nullif(developer_email, '') as developer_contact_email,
    nullif(developer_x_handle, '') as developer_contact_x,
    nullif(last_updated_by, '') as last_updated_by,
    'seed' as source_system,
    2 as source_rank,
    current_timestamp::timestamp_ntz as observed_at
from source_seed
where artemis_application_id is not null

