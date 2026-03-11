{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="address_labels",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    cluster_by=["artemis_chain_id", "address"],
    database="GOLD",
    schema="ADDRESS_LABELS",
    snowflake_warehouse="NEXT_GEN_XL",
    tags=["full_refresh_protected"],
    group="dimensions"
) }}

-- Gold layer: Published view of address_labels dimension
-- Clustered on [artemis_chain_id, address] for fast join performance
-- Column ordering: Immutable ID → Chain → Address → Labels → SCD → Metadata → Technical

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
    -- LABEL ATTRIBUTES
    -- ============================================================================
    artemis_application_id,
    artemis_category_id,
    artemis_sub_category_id,
    is_wallet,
    name,
    friendly_name,
    icon,

    -- ============================================================================
    -- SCD TYPE 2 FIELDS
    -- ============================================================================
    effective_start_ts,
    effective_end_ts,
    is_current,

    -- ============================================================================
    -- AUDIT METADATA
    -- ============================================================================
    source_system,
    source_priority,
    ingested_at,
    updated_at,

    -- ============================================================================
    -- TECHNICAL FIELDS
    -- ============================================================================
    change_id,
    address_label_sk,
    attribute_hash
from {{ ref("silver_address_labels") }}
{% if is_incremental() %}
    where change_id not in (select change_id from {{ this }})
{% endif %}
