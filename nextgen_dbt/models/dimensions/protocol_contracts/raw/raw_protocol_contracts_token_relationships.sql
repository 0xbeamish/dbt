{{ config(
    alias="protocol_contracts_token_relationships",
    materialized="view",
    database="RAW",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

select
    chain::varchar as chain,
    contract_address::varchar as contract_address,
    linked_chain::varchar as linked_chain,
    linked_token_address::varchar as linked_token_address,
    relationship_type::varchar as relationship_type,
    source_identifier::varchar as source_identifier,
    active_from::date as active_from,
    try_to_date(active_to::varchar) as active_to,
    notes::varchar as notes
from {{ ref("protocol_contracts_token_relationships_seed") }}
