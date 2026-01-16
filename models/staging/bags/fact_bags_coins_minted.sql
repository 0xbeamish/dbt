{{
    config(
        materialized='table',
        snowflake_warehouse='BAGS',
    )
}}

select distinct
    block_timestamp::date as date,
    decoded_accounts[3]:pubkey::string as mint_address
from {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }}
where program_id = 'dbcij3LWUppWqq96dh6gJWwBifmcGfLSB5D4DuSMaqN'
    and signers[0]::string = 'BAGSB9TpGrZxQbEsrEznv5jXXdwyP6AXerN8aVRiAmcv'
    and succeeded = true
    and decoded_accounts[3]:pubkey::string is not null
