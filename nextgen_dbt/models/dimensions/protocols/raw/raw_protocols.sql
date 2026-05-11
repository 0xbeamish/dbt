{{ config(
    alias="protocols",
    materialized="view",
    database="RAW",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

select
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
    source_system,
    metadata_json,
    -- Fix B-2 retire-flag columns (Chris ratify msg 2756). is_active + deprecated_date
    -- pass through from the seed; bronze normalizes is_active to boolean.
    is_active,
    deprecated_date
from {{ ref("protocols_seed") }}

