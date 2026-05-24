{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="chains",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="GOLD",
    schema="CHAINS_METADATA",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_chains", false),
    snowflake_warehouse='COMMON'
) }}

-- Gold layer: Unified Type 2 SCD dimension table for chains
-- Currently consolidates seed source, structured to support future sources (manual, API, etc.)
-- Provides current and historical views of chain metadata

with combined_sources as (
    -- Seed source (authoritative for initial chain metadata)
    -- Read all of silver each run: SCD2 closure rows reuse their existing change_id
    -- but carry updated effective_end_ts / is_current. A `change_id not in (...)` filter
    -- here would drop those rows and leave multiple is_current=true versions in gold (#4043).
    select *
    from {{ ref("silver_chains_metadata") }}

    -- Future: When manual/API sources are added, UNION ALL them here
    -- Pattern: union all select * from silver_chains_manual (add ref() when source exists)
),
deduplicated as (
    select *
    from combined_sources
    qualify row_number() over (
        partition by chain, vm_type, effective_start_ts
        order by source_rank asc, attribute_hash asc
    ) = 1
)

select
    artemis_chain_id,  -- Immutable ID for PK/FK relationships (constant across SCD2 versions)
    chain,
    vm_type,
    chain_id_format,
    chain_id_reference,
    legacy_chain_agnostic_id,
    native_token_contract_address,  -- Constructed: {legacy_chain_agnostic_id}:native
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
    effective_start_ts,
    effective_end_ts,
    is_current,
    source_system,
    source_rank,
    ingested_at,
    change_id,
    chain_sk,
    attribute_hash
from deduplicated

