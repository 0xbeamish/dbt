{{
    config(
        materialized="table",
        snowflake_warehouse="JUPITER",
    )
}}

with pools as (
    select distinct account_address
    from {{ source('SOLANA_FLIPSIDE', 'fact_token_account_owners') }}
    WHERE owner = 'AVzP2GeRmqGphJsMxWoqjpUifPpCret7LqWhD8NWQK49'
) 
, staked_perp_sol_addresses as (
    SELECT distinct stake_pubkey FROM solana_flipside.gov.fact_stake_accounts -- Jupiter Perps stakes some amount of SOL in order to generate yield on assets deposited in Perps
    WHERE authorized_staker = 'AVzP2GeRmqGphJsMxWoqjpUifPpCret7LqWhD8NWQK49'  -- Jupiter Perps account/authorized staker (same as above addres)
)
select 
    account_address as address,
    'perps pool' as name,
    'jupiter' as artemis_application_id,
    'solana' as chain,
    null as is_token,
    null as is_fungible,
    'perps_pool' as type,
    sysdate() as last_updated
from pools

UNION ALL

select
    stake_pubkey as address,
    'perps staked pool' as name,
    'jupiter' as artemis_application_id,
    'solana' as chain,
    null as is_token,
    null as is_fungible,
    'perps_pool' as type,
    sysdate() as last_updated
from staked_perp_sol_addresses
