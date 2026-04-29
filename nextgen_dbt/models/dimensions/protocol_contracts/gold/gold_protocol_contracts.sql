{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="protocol_contracts",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="GOLD",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL",
    tags=["full_refresh_protected"]
) }}

-- Gold layer: Published view of protocol_contracts dimension
-- Column ordering: Immutable ID → Chain Dimension → Contract Address → Protocol Dimension → Classification → Business Fields → SCD → Metadata → Technical

select
    -- ============================================================================
    -- IMMUTABLE SURROGATE KEY
    -- ============================================================================
    artemis_protocol_contract_id,

    -- ============================================================================
    -- CHAIN DIMENSION
    -- ============================================================================
    artemis_chain_id,
    chain,
    vm_type,

    -- ============================================================================
    -- CONTRACT NATURAL KEY
    -- ============================================================================
    contract_address,

    -- ============================================================================
    -- PROTOCOL DIMENSION
    -- ============================================================================
    artemis_protocol_id,
    protocol_code,
    protocol_name,

    -- ============================================================================
    -- CONTRACT CLASSIFICATION
    -- ============================================================================
    contract_type,
    contract_subtype,
    asset_class,
    peg_currency,
    description,

    -- ============================================================================
    -- PARENT-CHILD RELATIONSHIP
    -- ============================================================================
    parent_contract_address,

    -- ============================================================================
    -- BRIDGE-SPECIFIC FIELDS
    -- ============================================================================
    destination_chain_id,
    destination_chain,
    destination_vm_type,
    bridge_direction,

    -- ============================================================================
    -- TOKEN-SPECIFIC FIELDS
    -- ============================================================================
    token_symbol,
    token_name,
    decimals,

    -- ============================================================================
    -- DEPLOYMENT INFORMATION
    -- ============================================================================
    deployment_block,
    deployment_date,
    deployment_tx_hash,
    deployer_address,

    -- ============================================================================
    -- CONTRACT METADATA
    -- ============================================================================
    is_proxy,
    implementation_address,

    -- ============================================================================
    -- STATUS FIELDS
    -- ============================================================================
    is_active,
    deprecated_date,
    replacement_contract_id,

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
    source_identifier,
    first_observed_run_id,
    ingested_at,
    updated_at,

    -- ============================================================================
    -- TECHNICAL FIELDS
    -- ============================================================================
    change_id,
    protocol_contract_sk,
    attribute_hash
-- Read all of silver each run: SCD2 closure rows reuse their existing change_id
-- but carry updated effective_end_ts / is_current. A `change_id not in (...)` filter
-- here would drop those rows and leave multiple is_current=true versions in gold (#4043).
from {{ ref("silver_protocol_contracts") }}
