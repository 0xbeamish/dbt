{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="chains",
    materialized="incremental",
    unique_key=["chain", "vm_type", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="CHAINS_METADATA",
    snowflake_warehouse='COMMON'
) }}

with source_seed as (
    select *
    from {{ ref("raw_chains_metadata") }}
)

select
    lower(nullif(chain, '')) as chain,
    lower(nullif(vm_type, '')) as vm_type,
    nullif(chain_id_format, '') as chain_id_format,
    -- chain_id_reference: VARCHAR for consistency with settlement_chain_id and easier topology joins
    nullif(trim(chain_id_reference), '')::varchar as chain_id_reference,
    nullif(legacy_chain_agnostic_id, '') as legacy_chain_agnostic_id,
    nullif(native_token_symbol, '') as native_token_symbol,
    try_to_number(nullif(trim(native_token_decimals), '')) as native_token_decimals,
    nullif(chain_type, '') as chain_type,
    nullif(chain_category, '') as chain_category,
    lower(nullif(coingecko_id, '')) as coingecko_id,
    try_to_number(nullif(trim(wormhole_id), '')) as wormhole_id,
    nullif(gas_token_symbol, '') as gas_token_symbol,
    try_to_number(nullif(trim(gas_token_decimals), '')) as gas_token_decimals,
    lower(nullif(gas_token_coingecko_id, '')) as gas_token_coingecko_id,
    -- settlement_chain_id: VARCHAR, nullable (NULL for L1 chains, chain_id for L2 chains)
    -- Explicitly cast to VARCHAR to prevent numeric type inference from "1" value
    nullif(trim(settlement_chain_id), '')::varchar as settlement_chain_id,
    nullif(tech_stack, '') as tech_stack,
    lower(nullif(da_layer, '')) as da_layer,
    nullif(display_name, '') as display_name,
    nullif(block_explorer_url, '') as block_explorer_url,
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
    try_to_number(nullif(trim(enforced_token_decimals), '')) as enforced_token_decimals,
    try_to_date(nullif(trim(supply_start_date), '')) as supply_start_date,
    'seed' as source_system,
    1 as source_rank,  -- Seed is authoritative source
    current_timestamp::timestamp_ntz as observed_at,
    current_timestamp::timestamp_ntz as change_ts  -- Use observed_at as change timestamp for seed
from source_seed
where chain is not null
    and vm_type is not null

