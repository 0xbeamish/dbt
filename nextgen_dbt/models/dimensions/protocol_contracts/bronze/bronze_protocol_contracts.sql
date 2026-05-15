{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="protocol_contracts",
    materialized="incremental",
    unique_key=["artemis_protocol_contract_id", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

with raw_source as (
    select * from {{ ref("raw_protocol_contracts") }}
),

chains_lookup as (
    select
        chain,
        vm_type,
        artemis_chain_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),

destination_chains_lookup as (
    -- Lookup for destination_chain_id (bridges only)
    select
        chain,
        vm_type,
        artemis_chain_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),

protocols_lookup as (
    select
        protocol_code,
        artemis_protocol_id,
        protocol_name
    from {{ ref("gold_protocols") }}
    where is_current = true
)

select
    -- ============================================================================
    -- IMMUTABLE SURROGATE KEY
    -- ============================================================================
    concat(
        cl.artemis_chain_id,
        ':',
        lower(pc.contract_address)
    ) as artemis_protocol_contract_id,

    -- ============================================================================
    -- CHAIN DIMENSION (group all chain-related fields together)
    -- ============================================================================
    cl.artemis_chain_id,                           -- FK to chains (surrogate key)
    pc.chain,                                      -- Natural key
    pc.vm_type,                                    -- Natural key component

    -- ============================================================================
    -- CONTRACT NATURAL KEY (the on-chain identifier)
    --
    -- Address-case discipline: blanket LOWER() corrupts case-sensitive VM
    -- addresses (Base58/Base32/Base64-url have distinct upper/lower symbols).
    -- Gate LOWER() on vm_type per data-hive-mind feedback:
    --   case-preserve: svm, xrpl, tvm, stellar
    --   lowercase    : everything else (evm, movevm, nearvm, cosmos, etc.)
    -- Surrogate key (above) keeps lower() universally to preserve merge
    -- behavior for existing rows; the visible contract_address column flips
    -- to case-preserved for case-sensitive VMs so downstream joins work.
    -- ============================================================================
    case
        when cl.vm_type in ('svm', 'xrpl', 'tvm', 'stellar', 'ton')
            then nullif(pc.contract_address, '')
        else lower(nullif(pc.contract_address, ''))
    end as contract_address,

    -- ============================================================================
    -- PROTOCOL DIMENSION (group all protocol-related fields together)
    -- ============================================================================
    p.artemis_protocol_id,                         -- FK to protocols (surrogate key)
    lower(nullif(pc.protocol_code, '')) as protocol_code,  -- Natural key
    p.protocol_name,                               -- Denormalized display name

    -- ============================================================================
    -- CONTRACT CLASSIFICATION
    -- ============================================================================
    nullif(pc.contract_type, '') as contract_type,
    nullif(pc.contract_subtype, '') as contract_subtype,
    nullif(pc.asset_class, '') as asset_class,
    nullif(pc.peg_currency, '') as peg_currency,
    nullif(pc.description, '') as description,

    -- ============================================================================
    -- PARENT-CHILD RELATIONSHIP
    -- (Same address-case rule as contract_address above.)
    -- ============================================================================
    case
        when cl.vm_type in ('svm', 'xrpl', 'tvm', 'stellar', 'ton')
            then nullif(pc.parent_contract_address, '')
        else lower(nullif(pc.parent_contract_address, ''))
    end as parent_contract_address,

    -- ============================================================================
    -- BRIDGE-SPECIFIC FIELDS (NULL for non-bridges)
    -- ============================================================================
    dcl.artemis_chain_id as destination_chain_id,  -- FK to chains (via destination_chain)
    nullif(pc.destination_chain, '') as destination_chain,
    nullif(pc.destination_vm_type, '') as destination_vm_type,
    nullif(pc.bridge_direction, '') as bridge_direction,

    -- ============================================================================
    -- TOKEN-SPECIFIC FIELDS
    -- ============================================================================
    nullif(pc.token_symbol, '') as token_symbol,
    nullif(pc.token_name, '') as token_name,
    pc.decimals,

    -- ============================================================================
    -- DEPLOYMENT INFORMATION
    -- ============================================================================
    pc.deployment_block,
    pc.deployment_date,
    nullif(pc.deployment_tx_hash, '') as deployment_tx_hash,
    lower(nullif(pc.deployer_address, '')) as deployer_address,

    -- ============================================================================
    -- CONTRACT METADATA (technical)
    -- ============================================================================
    case
        when upper(coalesce(nullif(pc.is_proxy, ''), 'FALSE')) = 'TRUE' then true
        when upper(coalesce(nullif(pc.is_proxy, ''), 'FALSE')) = 'FALSE' then false
        else null
    end as is_proxy,
    lower(nullif(pc.implementation_address, '')) as implementation_address,

    -- ============================================================================
    -- STATUS FIELDS
    -- ============================================================================
    case
        when upper(coalesce(nullif(pc.is_active, ''), 'TRUE')) = 'TRUE' then true
        when upper(coalesce(nullif(pc.is_active, ''), 'TRUE')) = 'FALSE' then false
        else true
    end as is_active,
    pc.deprecated_date,
    nullif(pc.replacement_contract_id, '') as replacement_contract_id,

    -- ============================================================================
    -- AUDIT METADATA
    -- ============================================================================
    coalesce(nullif(pc.source_system, ''), 'seed') as source_system,
    nullif(pc.source_identifier, '') as source_identifier,
    nullif(pc.first_observed_run_id, '') as first_observed_run_id,
    current_timestamp::timestamp_ntz as observed_at,
    current_timestamp::timestamp_ntz as change_ts,  -- Use observed_at as change timestamp for seed
    current_timestamp::timestamp_ntz as ingested_at

from raw_source pc
inner join chains_lookup cl
    on pc.chain = cl.chain
    and pc.vm_type = cl.vm_type
inner join protocols_lookup p
    on lower(nullif(pc.protocol_code, '')) = p.protocol_code
left join destination_chains_lookup dcl
    on nullif(pc.destination_chain, '') = dcl.chain
    and nullif(pc.destination_vm_type, '') = dcl.vm_type
where pc.contract_address is not null
  and pc.protocol_code is not null