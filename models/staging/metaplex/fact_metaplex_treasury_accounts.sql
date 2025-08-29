{{
    config( 
        materialized="table",
        snowflake_warehouse="METAPLEX",
        unique_key="address"
    )
}}

with token_accounts as (
    select distinct(account_address)
    from {{ ref('fact_solana_token_account_to_mint') }}
    where lower(owner) = lower('BHkk3RTd4Ue6JnqXpa9QHTXbn575ycR8hxVmYx4E254k') -- Metaplex Treasury
)

select
    account_address as address
    , 'Metaplex DAO Treasury' as name
    , 'metaplex' as artemis_application_id
    , 'solana' as chain
    , null as is_token
    , null as is_fungible
    , 'treasury_pool' as type
    , TO_TIMESTAMP_NTZ('2025-08-29 15:00:00') as last_updated
from token_accounts