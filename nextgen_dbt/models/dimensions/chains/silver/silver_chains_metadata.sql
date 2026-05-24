{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="chains",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="SILVER",
    schema="CHAINS_METADATA",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_chains", false),
    snowflake_warehouse='COMMON'
) }}

-- Type 2 Slowly Changing Dimension (SCD) for chains from seed source
-- Tracks historical changes to chain metadata with effective_start_ts and effective_end_ts
--
-- SCD2 INCREMENTAL LOGIC:
-- When processing incrementally, we need to:
-- 1. Pull existing rows from Silver table (to update their effective_end_ts)
-- 2. Union with new rows from Bronze
-- 3. Recompute effective_end_ts for ALL rows based on complete timeline
-- This ensures previous versions are properly closed when new versions are created

with bronze_source as (
    select *
    from {{ ref("bronze_chains_metadata") }}
    {% if is_incremental() %}
        where observed_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),
-- For incremental runs, pull existing rows from Silver table to update their effective_end_ts
-- Only select base attributes needed for hash recomputation and SCD2 logic
existing_rows as (
    {% if is_incremental() %}
        select
            chain,
            vm_type,
            chain_id_format,
            chain_id_reference,
            legacy_chain_agnostic_id,
            native_token_symbol,
            native_token_decimals,
            chain_type,
            chain_category,
            coingecko_id,
            wormhole_id,
            gas_token_symbol,
            gas_token_decimals,
            gas_token_coingecko_id,
            settlement_chain_id,
            tech_stack,
            da_layer,
            display_name,
            block_explorer_url,
            is_stablecoin_supported,
            is_bam_supported,
            is_expensive,
            is_testnet,
            is_active,
            added_by,
            enforced_token_decimals,
            supply_start_date,
            effective_start_ts as change_ts,  -- Use effective_start_ts as change_ts for existing rows
            source_system,
            source_rank,
            ingested_at as observed_at,  -- Use ingested_at as observed_at for existing rows
            change_id,
            attribute_hash  -- For reference, but will be recomputed for consistency
        from {{ this }}
    {% else %}
        select
            null::varchar as chain,
            null::varchar as vm_type,
            null::varchar as chain_id_format,
            null::varchar as chain_id_reference,
            null::varchar as legacy_chain_agnostic_id,
            null::varchar as native_token_symbol,
            null::number as native_token_decimals,
            null::varchar as chain_type,
            null::varchar as chain_category,
            null::varchar as coingecko_id,
            null::number as wormhole_id,
            null::varchar as gas_token_symbol,
            null::number as gas_token_decimals,
            null::varchar as gas_token_coingecko_id,
            null::varchar as settlement_chain_id,
            null::varchar as tech_stack,
            null::varchar as da_layer,
            null::varchar as display_name,
            null::varchar as block_explorer_url,
            null::boolean as is_stablecoin_supported,
            null::boolean as is_bam_supported,
            null::boolean as is_expensive,
            null::boolean as is_testnet,
            null::boolean as is_active,
            null::varchar as added_by,
            null::number as enforced_token_decimals,
            null::date as supply_start_date,
            null::timestamp_ntz as change_ts,
            null::varchar as source_system,
            null::number as source_rank,
            null::timestamp_ntz as observed_at,
            null::varchar as change_id,
            null::varchar as attribute_hash
        where false
    {% endif %}
),
-- Prepare new rows from Bronze with hash computation
new_rows_with_hash as (
    select
        -- Create hash of all attribute columns to detect changes
        md5(
            concat_ws(
                '|',
                coalesce(chain, ''),
                coalesce(vm_type, ''),
                coalesce(chain_id_format, ''),
                coalesce(chain_id_reference, ''),
                coalesce(legacy_chain_agnostic_id, ''),
                coalesce(native_token_symbol, ''),
                coalesce(cast(native_token_decimals as varchar), ''),
                coalesce(chain_type, ''),
                coalesce(chain_category, ''),
                coalesce(coingecko_id, ''),
                coalesce(cast(wormhole_id as varchar), ''),
                coalesce(gas_token_symbol, ''),
                coalesce(cast(gas_token_decimals as varchar), ''),
                coalesce(gas_token_coingecko_id, ''),
                coalesce(settlement_chain_id, ''),
                coalesce(tech_stack, ''),
                coalesce(da_layer, ''),
                coalesce(display_name, ''),
                coalesce(block_explorer_url, ''),
                coalesce(cast(is_stablecoin_supported as varchar), ''),
                coalesce(cast(is_bam_supported as varchar), ''),
                coalesce(cast(is_expensive as varchar), ''),
                coalesce(cast(is_testnet as varchar), ''),
                coalesce(cast(is_active as varchar), ''),
                coalesce(added_by, ''),
                coalesce(cast(enforced_token_decimals as varchar), ''),
                coalesce(cast(supply_start_date as varchar), '')
            )
        ) as attribute_hash,
        -- Generate change_id for this specific change
        {{ dbt_utils.generate_surrogate_key([
            "chain",
            "vm_type",
            "change_ts",
            "source_system"
        ]) }} as change_id,
        chain,
        vm_type,
        chain_id_format,
        chain_id_reference,
        legacy_chain_agnostic_id,
        native_token_symbol,
        native_token_decimals,
        chain_type,
        chain_category,
        coingecko_id,
        wormhole_id,
        gas_token_symbol,
        gas_token_decimals,
        gas_token_coingecko_id,
        settlement_chain_id,
        tech_stack,
        da_layer,
        display_name,
        block_explorer_url,
        is_stablecoin_supported,
        is_bam_supported,
        is_expensive,
        is_testnet,
        is_active,
        added_by,
        enforced_token_decimals,
        supply_start_date,
        change_ts,
        source_system,
        source_rank,
        observed_at
    from bronze_source
),
-- Union existing and new rows for complete timeline
all_rows as (
    select
        chain,
        vm_type,
        chain_id_format,
        chain_id_reference,
        legacy_chain_agnostic_id,
        native_token_symbol,
        native_token_decimals,
        chain_type,
        chain_category,
        coingecko_id,
        wormhole_id,
        gas_token_symbol,
        gas_token_decimals,
        gas_token_coingecko_id,
        settlement_chain_id,
        tech_stack,
        da_layer,
        display_name,
        block_explorer_url,
        is_stablecoin_supported,
        is_bam_supported,
        is_expensive,
        is_testnet,
        is_active,
        added_by,
        enforced_token_decimals,
        supply_start_date,
        change_ts,
        source_system,
        source_rank,
        observed_at,
        change_id,
        attribute_hash
    from existing_rows
    
    union all
    
    select
        chain,
        vm_type,
        chain_id_format,
        chain_id_reference,
        legacy_chain_agnostic_id,
        native_token_symbol,
        native_token_decimals,
        chain_type,
        chain_category,
        coingecko_id,
        wormhole_id,
        gas_token_symbol,
        gas_token_decimals,
        gas_token_coingecko_id,
        settlement_chain_id,
        tech_stack,
        da_layer,
        display_name,
        block_explorer_url,
        is_stablecoin_supported,
        is_bam_supported,
        is_expensive,
        is_testnet,
        is_active,
        added_by,
        enforced_token_decimals,
        supply_start_date,
        change_ts,
        source_system,
        source_rank,
        observed_at,
        change_id,
        attribute_hash
    from new_rows_with_hash
),
with_hash as (
    select
        *,
        -- Compute artemis_chain_id for all rows (existing rows already have it, but recompute for consistency)
        {{ dbt_utils.generate_surrogate_key([
            "chain",
            "vm_type"
        ]) }} as artemis_chain_id,
        -- Recompute attribute_hash for existing rows (should match, but ensures consistency)
        md5(
            concat_ws(
                '|',
                coalesce(chain, ''),
                coalesce(vm_type, ''),
                coalesce(chain_id_format, ''),
                coalesce(chain_id_reference, ''),
                coalesce(legacy_chain_agnostic_id, ''),
                coalesce(native_token_symbol, ''),
                coalesce(cast(native_token_decimals as varchar), ''),
                coalesce(chain_type, ''),
                coalesce(chain_category, ''),
                coalesce(coingecko_id, ''),
                coalesce(cast(wormhole_id as varchar), ''),
                coalesce(gas_token_symbol, ''),
                coalesce(cast(gas_token_decimals as varchar), ''),
                coalesce(gas_token_coingecko_id, ''),
                coalesce(settlement_chain_id, ''),
                coalesce(tech_stack, ''),
                coalesce(da_layer, ''),
                coalesce(display_name, ''),
                coalesce(block_explorer_url, ''),
                coalesce(cast(is_stablecoin_supported as varchar), ''),
                coalesce(cast(is_bam_supported as varchar), ''),
                coalesce(cast(is_expensive as varchar), ''),
                coalesce(cast(is_testnet as varchar), ''),
                coalesce(cast(is_active as varchar), ''),
                coalesce(added_by, ''),
                coalesce(cast(enforced_token_decimals as varchar), ''),
                coalesce(cast(supply_start_date as varchar), '')
            )
        ) as recomputed_attribute_hash
    from all_rows
),
change_detection as (
    select
        *,
        lag(recomputed_attribute_hash) over (
            partition by chain, vm_type
            order by change_ts asc, source_rank asc, recomputed_attribute_hash asc
        ) as previous_hash
    from with_hash
),
actual_changes as (
    select *
    from change_detection
    where previous_hash is null or recomputed_attribute_hash <> previous_hash
),
scd_windowing as (
    select
        *,
        lead(change_ts) over (
            partition by chain, vm_type
            order by change_ts asc, source_rank asc, recomputed_attribute_hash asc
        ) as next_change_ts
    from actual_changes
)

select
    -- Artemis immutable chain identifier: deterministic hash of chain + vm_type
    -- This ID remains constant across all SCD2 versions for the same chain
    -- Used as PK/FK in fact tables for joins to dimension table
    artemis_chain_id,
    chain,
    vm_type,
    chain_id_format,
    chain_id_reference,
    legacy_chain_agnostic_id,
    -- Construct native_token_contract_address: {legacy_chain_agnostic_id}:native
    -- e.g., 'eip155:1:native' for Ethereum
    case
        when legacy_chain_agnostic_id is not null
            then legacy_chain_agnostic_id || ':native'
        else null
    end as native_token_contract_address,
    native_token_symbol,
    native_token_decimals,
    chain_type,
    chain_category,
    coingecko_id,
    wormhole_id,
    gas_token_symbol,
    gas_token_decimals,
    gas_token_coingecko_id,
    settlement_chain_id,
    tech_stack,
    da_layer,
    display_name,
    block_explorer_url,
    is_stablecoin_supported,
    is_bam_supported,
    is_expensive,
    is_testnet,
    is_active,
    added_by,
    enforced_token_decimals,
    supply_start_date,
    change_ts as effective_start_ts,
    coalesce(
        next_change_ts - interval '0.001 seconds',
        to_timestamp_ntz('9999-12-31')
    ) as effective_end_ts,
    next_change_ts is null as is_current,
    source_system,
    source_rank,
    observed_at as ingested_at,
    change_id,
    {{ dbt_utils.generate_surrogate_key([
        "chain",
        "vm_type",
        "change_ts",
        "recomputed_attribute_hash",
        "source_rank"
    ]) }} as chain_sk,
    recomputed_attribute_hash as attribute_hash
from scd_windowing

