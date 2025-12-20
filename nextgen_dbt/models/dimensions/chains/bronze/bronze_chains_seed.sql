{{ config(
    alias="bronze_chains_seed",
    materialized="incremental",
    unique_key=["chain", "vm_type", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="CHAINS_METADATA"
) }}

with source_seed as (
    select *
    from {{ ref("raw_chains_seed") }}
)

select
    lower(nullif(chain, '')) as chain,
    lower(nullif(vm_type, '')) as vm_type,
    nullif(chain_id_format, '') as chain_id_format,
    try_to_number(nullif(trim(chain_id_number), '')) as chain_id_number,
    nullif(legacy_chain_agnostic_id, '') as legacy_chain_agnostic_id,
    nullif(native_token_symbol, '') as native_token_symbol,
    try_to_number(nullif(trim(native_token_decimals), '')) as native_token_decimals,
    nullif(chain_type, '') as chain_type,
    nullif(chain_category, '') as chain_category,
    lower(nullif(coingecko_id, '')) as coingecko_id,
    try_to_number(nullif(trim(wormhole_id), '')) as wormhole_id,
    case
        when upper(coalesce(is_stablecoin_supported, 'TRUE')) = 'TRUE' then true
        when upper(is_stablecoin_supported) = 'FALSE' then false
        else null
    end as is_stablecoin_supported,
    case
        when upper(coalesce(is_bam_supported, 'TRUE')) = 'TRUE' then true
        when upper(is_bam_supported) = 'FALSE' then false
        else null
    end as is_bam_supported,
    case
        when upper(coalesce(is_expensive, 'FALSE')) = 'TRUE' then true
        when upper(is_expensive) = 'FALSE' then false
        else null
    end as is_expensive,
    case
        when upper(coalesce(is_testnet, 'FALSE')) = 'TRUE' then true
        when upper(is_testnet) = 'FALSE' then false
        else null
    end as is_testnet,
    case
        when upper(coalesce(is_active, 'TRUE')) = 'TRUE' then true
        when upper(is_active) = 'FALSE' then false
        else null
    end as is_active,
    nullif(added_by, '') as added_by,
    'seed' as source_system,
    1 as source_rank,  -- Seed is authoritative source
    current_timestamp::timestamp_ntz as observed_at,
    current_timestamp::timestamp_ntz as change_ts  -- Use observed_at as change timestamp for seed
from source_seed
where chain is not null
    and vm_type is not null

