{{
    config(
        materialized="table",
        snowflake_warehouse="MORPHO"
    )
}}

with latest_extraction as (
    select
        source_json,
        extraction_date
    from {{ source("PROD_LANDING", "raw_morpho_curators") }}
    where
        extraction_date = (
            select max(extraction_date)
            from {{ source("PROD_LANDING", "raw_morpho_curators") }}
        )
)

, flattened_curators as (
    select
        curator.value:id::string as curator_id,
        curator.value:name::string as curator_name,
        curator.value:verified::boolean as is_verified,
        curator.value:description::string as description,
        curator.value:addresses as addresses_array
    from latest_extraction,
        lateral flatten(input => parse_json(source_json)) as curator
)

, curator_addresses as (
    select
        c.curator_id,
        c.curator_name,
        c.is_verified,
        c.description,
        lower(addr.value:address::string) as curator_address,
        addr.value:chainId::int as chain_id
    from flattened_curators c,
        lateral flatten(input => c.addresses_array) as addr
)

select
    curator_id,
    curator_name,
    is_verified,
    description,
    curator_address,
    chain_id
from curator_addresses
