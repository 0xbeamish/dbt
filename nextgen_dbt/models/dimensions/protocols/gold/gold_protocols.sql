{{ config(
    alias="protocols",
    materialized="view",
    database="GOLD",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

-- Gold layer: Published view of protocols dimension
-- All SCD Type 2 logic and full refresh protection handled in Silver
-- Future: When additional sources (manual, API) are added, use incremental materialization with UNION pattern
-- Column ordering aligned with chains dimension pattern:
--   immutable_id → natural_key → business_columns → scd_fields → metadata → change_id → surrogate_key → attribute_hash

select
    artemis_protocol_id,  -- Immutable surrogate key for PK/FK relationships (constant across SCD2 versions)
    protocol_code,  -- Natural key (business identifier like 'uniswap', 'aave', etc.)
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
    effective_start_ts,
    effective_end_ts,
    is_current,
    source_system,
    ingested_at,
    change_id,
    protocol_sk,  -- Version-specific surrogate key (unique per SCD2 version)
    attribute_hash
from {{ ref("silver_protocols") }}

