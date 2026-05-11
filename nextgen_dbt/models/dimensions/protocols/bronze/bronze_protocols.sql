{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="protocols",
    materialized="incremental",
    unique_key=["protocol_code", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

with source_seed as (
    select *
    from {{ ref("raw_protocols") }}
)

select
    lower(nullif(protocol_code, '')) as protocol_code,
    {{ dbt_utils.generate_surrogate_key(["lower(nullif(protocol_code, ''))"]) }} as artemis_protocol_id,
    nullif(protocol_name, '') as protocol_name,
    nullif(protocol_name_clean, '') as protocol_name_clean,
    try_parse_json(nullif(aliases, '')) as aliases,
    nullif(protocol_type, '') as protocol_type,
    nullif(category_code, '') as category_code,
    nullif(subcategory_code, '') as subcategory_code,
    nullif(coingecko_id, '') as coingecko_id,
    try_to_number(nullif(trim(ecosystem_id), '')) as ecosystem_id,
    try_to_number(nullif(trim(defillama_protocol_id), '')) as defillama_protocol_id,
    case
        when upper(coalesce(is_visible, 'TRUE')) = 'TRUE' then true
        when upper(is_visible) = 'FALSE' then false
        else null
    end as is_visible,
    nullif(token_symbol, '') as token_symbol,
    nullif(icon_url, '') as icon_url,
    nullif(description, '') as description,
    nullif(website_url, '') as website_url,
    nullif(github_url, '') as github_url,
    nullif(x_handle, '') as x_handle,
    nullif(discord_handle, '') as discord_handle,
    nullif(developer_org, '') as developer_org,
    nullif(developer_contact_email, '') as developer_contact_email,
    nullif(developer_contact_x, '') as developer_contact_x,
    nullif(updated_by, '') as updated_by,
    coalesce(nullif(source_system, ''), 'seed') as source_system,
    try_parse_json(nullif(metadata_json, '')) as metadata_json,
    -- Fix B-2 retire-flag columns (Chris ratify msg 2756). Coerce is_active to boolean
    -- (defaults to TRUE when blank). deprecated_date passes through.
    case
        when upper(coalesce(cast(is_active as varchar), 'TRUE')) = 'TRUE' then true
        when upper(cast(is_active as varchar)) = 'FALSE' then false
        else true
    end as is_active,
    deprecated_date,
    current_timestamp::timestamp_ntz as observed_at,
    current_timestamp::timestamp_ntz as change_ts  -- Use observed_at as change timestamp for seed
from source_seed
where protocol_code is not null

