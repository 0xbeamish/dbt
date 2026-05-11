{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="protocol_contracts",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="SILVER",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_protocols", false)
) }}

-- Type 2 Slowly Changing Dimension (SCD) for protocol contracts from seed source
-- Tracks historical changes to contract metadata with effective_start_ts and effective_end_ts
--
-- SCD2 INCREMENTAL LOGIC:
-- When processing incrementally, we need to:
-- 1. Pull existing rows from Silver table (to update their effective_end_ts)
-- 2. Union with new rows from Bronze
-- 3. Recompute effective_end_ts for ALL rows based on complete timeline
-- This ensures previous versions are properly closed when new versions are created

with bronze_source as (
    select *
    from {{ ref("bronze_protocol_contracts") }}
    {% if is_incremental() %}
        where observed_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),
-- For incremental runs, pull existing rows from Silver table to update their effective_end_ts
existing_rows as (
    {% if is_incremental() %}
        select
            artemis_protocol_contract_id,
            artemis_chain_id,
            chain,
            vm_type,
            contract_address,
            artemis_protocol_id,
            protocol_code,
            protocol_name,
            contract_type,
            contract_subtype,
            asset_class,
            peg_currency,
            description,
            parent_contract_address,
            destination_chain_id,
            destination_chain,
            destination_vm_type,
            bridge_direction,
            token_symbol,
            token_name,
            decimals,
            deployment_block,
            deployment_date,
            deployment_tx_hash,
            deployer_address,
            is_proxy,
            implementation_address,
            is_active,
            deprecated_date,
            replacement_contract_id,
            source_system,
            source_identifier,
            first_observed_run_id,
            effective_start_ts as change_ts,
            ingested_at as observed_at,
            change_id,
            attribute_hash
        from {{ this }}
    {% else %}
        select
            null::varchar as artemis_protocol_contract_id,
            null::varchar as artemis_chain_id,
            null::varchar as chain,
            null::varchar as vm_type,
            null::varchar as contract_address,
            null::varchar as artemis_protocol_id,
            null::varchar as protocol_code,
            null::varchar as protocol_name,
            null::varchar as contract_type,
            null::varchar as contract_subtype,
            null::varchar as asset_class,
            null::varchar as peg_currency,
            null::varchar as description,
            null::varchar as parent_contract_address,
            null::varchar as destination_chain_id,
            null::varchar as destination_chain,
            null::varchar as destination_vm_type,
            null::varchar as bridge_direction,
            null::varchar as token_symbol,
            null::varchar as token_name,
            null::number as decimals,
            null::number as deployment_block,
            null::date as deployment_date,
            null::varchar as deployment_tx_hash,
            null::varchar as deployer_address,
            null::boolean as is_proxy,
            null::varchar as implementation_address,
            null::boolean as is_active,
            null::date as deprecated_date,
            null::varchar as replacement_contract_id,
            null::varchar as source_system,
            null::varchar as source_identifier,
            null::varchar as first_observed_run_id,
            null::timestamp_ntz as change_ts,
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
                coalesce(protocol_code, ''),
                coalesce(protocol_name, ''),
                coalesce(contract_type, ''),
                coalesce(contract_subtype, ''),
                coalesce(asset_class, ''),
                coalesce(peg_currency, ''),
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
        {{ dbt_utils.generate_surrogate_key([
            "artemis_protocol_contract_id",
            "change_ts",
            "source_system"
        ]) }} as change_id,
        artemis_protocol_contract_id,
        artemis_chain_id,
        chain,
        vm_type,
        contract_address,
        artemis_protocol_id,
        protocol_code,
        protocol_name,
        contract_type,
        contract_subtype,
        asset_class,
        peg_currency,
        description,
        parent_contract_address,
        destination_chain_id,
        destination_chain,
        destination_vm_type,
        bridge_direction,
        token_symbol,
        token_name,
        decimals,
        deployment_block,
        deployment_date,
        deployment_tx_hash,
        deployer_address,
        is_proxy,
        implementation_address,
        is_active,
        deprecated_date,
        replacement_contract_id,
        source_system,
        source_identifier,
        first_observed_run_id,
        change_ts,
        observed_at
    from bronze_source
),
-- Union existing and new rows for complete timeline
all_rows as (
    select
        artemis_protocol_contract_id,
        artemis_chain_id,
        chain,
        vm_type,
        contract_address,
        artemis_protocol_id,
        protocol_code,
        protocol_name,
        contract_type,
        contract_subtype,
        asset_class,
        peg_currency,
        description,
        parent_contract_address,
        destination_chain_id,
        destination_chain,
        destination_vm_type,
        bridge_direction,
        token_symbol,
        token_name,
        decimals,
        deployment_block,
        deployment_date,
        deployment_tx_hash,
        deployer_address,
        is_proxy,
        implementation_address,
        is_active,
        deprecated_date,
        replacement_contract_id,
        source_system,
        source_identifier,
        first_observed_run_id,
        change_ts,
        observed_at,
        change_id,
        attribute_hash
    from existing_rows

    union all

    select
        artemis_protocol_contract_id,
        artemis_chain_id,
        chain,
        vm_type,
        contract_address,
        artemis_protocol_id,
        protocol_code,
        protocol_name,
        contract_type,
        contract_subtype,
        asset_class,
        peg_currency,
        description,
        parent_contract_address,
        destination_chain_id,
        destination_chain,
        destination_vm_type,
        bridge_direction,
        token_symbol,
        token_name,
        decimals,
        deployment_block,
        deployment_date,
        deployment_tx_hash,
        deployer_address,
        is_proxy,
        implementation_address,
        is_active,
        deprecated_date,
        replacement_contract_id,
        source_system,
        source_identifier,
        first_observed_run_id,
        change_ts,
        observed_at,
        change_id,
        attribute_hash
    from new_rows_with_hash
),
change_detection as (
    select
        *,
        lag(attribute_hash) over (
            partition by artemis_protocol_contract_id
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
            partition by artemis_protocol_contract_id
            order by change_ts asc, attribute_hash asc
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
    change_ts as effective_start_ts,
    coalesce(
        next_change_ts - interval '0.001 seconds',
        to_timestamp_ntz('9999-12-31')
    ) as effective_end_ts,
    -- Fix B-1 retire-flag wiring (Chris ratify msg 2727; predicate per msg 2675).
    -- is_current = TRUE requires BOTH:
    --   (a) SCD2 "latest version of this NK" — no successor row exists (next_change_ts is null).
    --   (b) Retire predicate not tripped — is_active=TRUE AND (deprecated_date IS NULL
    --       OR deprecated_date > current_date). EXCLUSIVE cutoff: is_current flips to FALSE
    --       at midnight UTC of the deprecated_date.
    -- Retired rows ARE still emitted in silver (audit-trail intact per the canonical
    -- principle stack in `nextgen_dbt/models/dimensions/CLAUDE.md`); only is_current
    -- flips to FALSE. The 0-current state is the intentional retire shape the hybrid
    -- detective test (PR #4421) allows for retired NKs.
    -- coalesce(is_active, TRUE) defensively treats NULL as active (seed default is TRUE;
    -- legacy rows without the column may surface as NULL).
    (
        next_change_ts is null
        and coalesce(is_active, TRUE) = TRUE
        and (deprecated_date is null or deprecated_date > current_date)
    ) as is_current,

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
