{{ config(
    alias="dim_ft_contract_metadata",
    materialized="view",
    database="RAW",
    schema="NEAR",
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="near"
) }}

{# RAW layer: deduped view over Flipside NEAR_FLIPSIDE.CORE.DIM_FT_CONTRACT_METADATA.
   Source is NOT unique on CONTRACT_ADDRESS — cross-chain bridges add multiple
   rows per contract (e.g., USDC with SOURCE_CHAIN='ethereum' and a native row).
   Dedup policy (approved): prefer rows where SOURCE_CHAIN IS NULL (the canonical
   NEP-141 contract registration), then fall back to the most recently modified. #}

with base as (
    select
        contract_address::varchar(16777216)        as contract_address,
        name::varchar(16777216)                    as name,
        symbol::varchar(16777216)                  as symbol,
        decimals::number(38,0)                     as decimals,
        source_chain::varchar(16777216)            as source_chain,
        crosschain_token_contract::varchar(16777216) as crosschain_token_contract,
        asset_identifier::varchar(16777216)        as asset_identifier,
        modified_timestamp::timestamp_ntz          as modified_timestamp,
        dim_ft_contract_metadata_id::varchar(32)   as dim_ft_contract_metadata_id
    from {{ source("NEAR_FLIPSIDE", "dim_ft_contract_metadata") }}
    qualify row_number() over (
        partition by contract_address
        order by
            case when source_chain is null then 0 else 1 end,
            modified_timestamp desc
    ) = 1
)

select
    contract_address,
    name,
    symbol,
    decimals,
    source_chain,
    crosschain_token_contract,
    asset_identifier,
    dim_ft_contract_metadata_id,
    current_timestamp::timestamp_ntz               as ingested_at,
    current_timestamp::timestamp_ntz               as updated_at
from base
