{{ config(
    alias="protocol_contracts",
    materialized="view",
    database="RAW",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

select
    protocol_code::varchar as protocol_code,
    chain::varchar as chain,
    vm_type::varchar as vm_type,
    contract_address::varchar as contract_address,
    contract_type::varchar as contract_type,
    contract_subtype::varchar as contract_subtype,
    asset_class::varchar as asset_class,
    peg_currency::varchar as peg_currency,
    token_symbol::varchar as token_symbol,
    token_name::varchar as token_name,
    decimals::number as decimals,
    deployment_block::number as deployment_block,
    try_to_date(deployment_date::varchar) as deployment_date,
    deployment_tx_hash::varchar as deployment_tx_hash,
    deployer_address::varchar as deployer_address,
    description::varchar as description,
    parent_contract_address::varchar as parent_contract_address,
    destination_chain_id::varchar as destination_chain_id,
    destination_chain::varchar as destination_chain,
    destination_vm_type::varchar as destination_vm_type,
    bridge_direction::varchar as bridge_direction,
    is_proxy::varchar as is_proxy,
    implementation_address::varchar as implementation_address,
    is_active::varchar as is_active,
    try_to_date(deprecated_date::varchar) as deprecated_date,
    replacement_contract_id::varchar as replacement_contract_id,
    source_system::varchar as source_system,
    source_identifier::varchar as source_identifier,
    first_observed_run_id::varchar as first_observed_run_id
from {{ ref("protocol_contracts_seed") }}
