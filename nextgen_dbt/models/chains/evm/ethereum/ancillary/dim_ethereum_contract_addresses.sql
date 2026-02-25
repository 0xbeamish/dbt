{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="dim_ethereum_contract_addresses",
    materialized="incremental",
    unique_key="contract_address",
    incremental_strategy="merge",
    enabled=false,
    group="ethereum"
) }}

-- OUTPUT layer: Contract discovery for Ethereum-specific enrichment
-- Phase 2: Used for address labeling, contract analytics
-- Uses distinct_contract_addresses macro to find contract deployments from traces

with contract_deployments as (
    {{ distinct_contract_addresses('ethereum') }}
),

normalized_and_hashed as (
    select
        block_timestamp,
        -- Address normalization: lowercase contract address
        lower(contract_address) as contract_address,
        type as deployment_type,
        -- Metadata
        'flipside' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        -- Row hash
        md5(concat_ws('|',
            coalesce(lower(contract_address), ''),
            coalesce(type, ''),
            coalesce(block_timestamp::varchar, '')
        )) as row_hash
    from contract_deployments
)

select * from normalized_and_hashed
{% if is_incremental() %}
    where (contract_address, row_hash) not in (
        select contract_address, row_hash from {{ this }}
    )
{% endif %}

