{{ config(
    alias="protocol_contracts",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="SILVER",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL",
    tags=["full_refresh_protected"]
) }}

with bronze_source as (
    select *
    from {{ ref("bronze_protocol_contracts") }}
    {% if is_incremental() %}
        where observed_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),

with_hash as (
    select
        *,
        -- Attribute hash (mutable fields only)
        md5(
            concat_ws(
                '|',
                coalesce(protocol_code, ''),
                coalesce(protocol_name, ''),
                coalesce(contract_type, ''),
                coalesce(contract_subtype, ''),
                coalesce(asset_class, ''),
                coalesce(token_symbol, ''),
                coalesce(token_name, ''),
                coalesce(cast(decimals as varchar), ''),
                coalesce(cast(deployment_block as varchar), ''),
                coalesce(to_char(deployment_date, 'YYYY-MM-DD'), ''),
                coalesce(deployment_tx_hash, ''),
                coalesce(deployer_address, ''),
                coalesce(description, ''),
                coalesce(parent_contract_address, ''),
                coalesce(destination_chain_id, ''),
                coalesce(destination_chain, ''),
                coalesce(destination_vm_type, ''),
                coalesce(bridge_direction, ''),
                coalesce(cast(is_proxy as varchar), ''),
                coalesce(implementation_address, ''),
                coalesce(cast(is_active as varchar), ''),
                coalesce(to_char(deprecated_date, 'YYYY-MM-DD'), ''),
                coalesce(replacement_contract_id, ''),
                coalesce(source_system, '')
            )
        ) as attribute_hash,
        -- Change ID (unique per version)
        {{ dbt_utils.generate_surrogate_key([
            "artemis_protocol_contract_id",
            "observed_at",
            "source_system"
        ]) }} as change_id,
        observed_at as change_ts
    from bronze_source
),

change_detection as (
    select
        *,
        lag(attribute_hash) over (
            partition by artemis_protocol_contract_id
            order by change_ts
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
            partition by artemis_protocol_contract_id
            order by change_ts
        ) as next_change_ts
    from actual_changes
)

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
    source_identifier,
    first_observed_run_id,
    observed_at as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,

    -- ============================================================================
    -- TECHNICAL FIELDS
    -- ============================================================================
    change_id,
    {{ dbt_utils.generate_surrogate_key([
        "artemis_protocol_contract_id",
        "change_ts",
        "attribute_hash"
    ]) }} as protocol_contract_sk,
    attribute_hash
from scd_windowing
