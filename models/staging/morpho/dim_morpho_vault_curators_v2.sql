{{
    config(
        materialized="table",
        snowflake_warehouse="MORPHO"
    )
}}

{#
    Vault-level curator associations from the Morpho v2 API (blue-api.morpho.org).
    This is the official curator mapping used by Morpho's dashboard and Dune queries.
    Unlike the on-chain owner/curator roles, this represents Morpho's metadata-level
    curator association where a curator can manage vaults they don't own.
#}

with latest_extraction as (
    select
        source_json,
        extraction_date
    from {{ source("PROD_LANDING", "raw_morpho_vault_curators_v2") }}
    where
        extraction_date = (
            select max(extraction_date)
            from {{ source("PROD_LANDING", "raw_morpho_vault_curators_v2") }}
        )
)

, flattened_vaults as (
    select
        lower(vault.value:address::string) as vault_address,
        vault.value:name::string as vault_name,
        vault.value:chain:id::int as chain_id,
        vault.value:chain:network::string as chain,
        vault.value:totalAssetsUsd::float as total_assets_usd,
        vault.value:curators:items as curators_array
    from latest_extraction,
        lateral flatten(input => parse_json(source_json)) as vault
)

, vault_curator_pairs as (
    select
        v.vault_address,
        v.vault_name,
        v.chain_id,
        v.chain,
        v.total_assets_usd,
        curator.value:name::string as curator_name
    from flattened_vaults v,
        lateral flatten(input => v.curators_array, outer => true) as curator
)

select
    vault_address,
    vault_name,
    chain_id,
    chain,
    total_assets_usd,
    coalesce(curator_name, 'Unknown') as curator_name
from vault_curator_pairs
