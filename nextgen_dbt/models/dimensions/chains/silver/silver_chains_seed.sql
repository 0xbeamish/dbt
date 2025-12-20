{{ config(
    alias="silver_chains_seed",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    database="SILVER",
    schema="CHAINS_METADATA"
) }}

-- Type 2 Slowly Changing Dimension (SCD) for chains from seed source
-- Tracks historical changes to chain metadata with effective_start_ts and effective_end_ts

with bronze_source as (
    select *
    from {{ ref("bronze_chains_seed") }}
    {% if is_incremental() %}
        where observed_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),
with_hash as (
    select
        *,
        -- Create hash of all attribute columns to detect changes
        md5(
            concat_ws(
                '|',
                coalesce(chain, ''),
                coalesce(vm_type, ''),
                coalesce(chain_id_format, ''),
                coalesce(cast(chain_id_number as varchar), ''),
                coalesce(legacy_chain_agnostic_id, ''),
                coalesce(native_token_symbol, ''),
                coalesce(cast(native_token_decimals as varchar), ''),
                coalesce(chain_type, ''),
                coalesce(chain_category, ''),
                coalesce(coingecko_id, ''),
                coalesce(cast(wormhole_id as varchar), ''),
                coalesce(cast(is_stablecoin_supported as varchar), ''),
                coalesce(cast(is_bam_supported as varchar), ''),
                coalesce(cast(is_expensive as varchar), ''),
                coalesce(cast(is_testnet as varchar), ''),
                coalesce(cast(is_active as varchar), ''),
                coalesce(added_by, '')
            )
        ) as attribute_hash,
        -- Generate change_id for this specific change
        {{ dbt_utils.generate_surrogate_key([
            "chain",
            "vm_type",
            "change_ts",
            "source_system"
        ]) }} as change_id
    from bronze_source
),
change_detection as (
    select
        *,
        lag(attribute_hash) over (
            partition by chain, vm_type
            order by change_ts, source_rank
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
            partition by chain, vm_type
            order by change_ts, source_rank
        ) as next_change_ts
    from actual_changes
)

select
    -- Artemis immutable chain identifier: deterministic hash of chain + vm_type
    -- This ID remains constant across all SCD2 versions for the same chain
    -- Used as PK/FK in fact tables for joins to dimension table
    {{ dbt_utils.generate_surrogate_key([
        "chain",
        "vm_type"
    ]) }} as artemis_chain_id,
    chain,
    vm_type,
    chain_id_format,
    chain_id_number,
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
    is_stablecoin_supported,
    is_bam_supported,
    is_expensive,
    is_testnet,
    is_active,
    added_by,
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
        "attribute_hash",
        "source_rank"
    ]) }} as chain_sk,
    attribute_hash
from scd_windowing

