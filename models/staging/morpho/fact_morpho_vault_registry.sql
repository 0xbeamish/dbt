{{
    config(
        materialized="table",
        snowflake_warehouse="MORPHO"
    )
}}

{#
    Vault registry: parses the latest Morpho API landing JSON into vault metadata.
    Materialized as a table (not incremental) since it always reads the latest extraction.
#}

with latest_extraction as (
    select
        source_json,
        extraction_date
    from {{ source("PROD_LANDING", "raw_morpho_vault_curator_data") }}
    where
        extraction_date = (
            select max(extraction_date)
            from {{ source("PROD_LANDING", "raw_morpho_vault_curator_data") }}
        )
)

, vault_registry as (
    select
        lower(vault.value:address::string) as vault_address,
        vault.value:name::string as vault_name,
        vault.value:symbol::string as vault_symbol,
        vault.value:chain:network::string as chain,
        vault.value:chain:id::int as chain_id,
        vault.value:asset:symbol::string as asset_symbol,
        lower(vault.value:asset:address::string) as asset_address,
        vault.value:asset:decimals::int as asset_decimals,
        to_timestamp(vault.value:creationTimestamp::int)::date as creation_date,
        lower(vault.value:creatorAddress::string) as creator_address,
        vault.value:state:apy::float as current_apy,
        vault.value:state:netApy::float as current_net_apy,
        vault.value as vault_obj,
        case
            when vault.value:chain:id::int = 1 then 'ethereum'
            when vault.value:chain:id::int = 8453 then 'base'
            when vault.value:chain:id::int = 42161 then 'arbitrum'
            when vault.value:chain:id::int = 137 then 'polygon'
            when vault.value:chain:id::int = 10 then 'optimism'
            else null
        end as flipside_chain_key
    from latest_extraction,
        lateral flatten(input => parse_json(source_json)) as vault
)

select * from vault_registry
