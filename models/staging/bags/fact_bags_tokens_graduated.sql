{{
    config(
        materialized='table',
        snowflake_warehouse='BAGS',
    )
}}

with bags_minted_tokens as (
    select distinct mint_address
    from {{ ref('fact_bags_coins_minted') }}
)

select distinct
    e.block_timestamp::date as date,
    decoded_accounts[13]:pubkey::string as mint_address
from {{ source('SOLANA_FLIPSIDE', 'ez_events_decoded') }} e
where e.program_id = 'dbcij3LWUppWqq96dh6gJWwBifmcGfLSB5D4DuSMaqN'
    and e.signers[0]::string in (
        'CQdrEsYAxRqkwmpycuTwnMKggr3cr9fqY8Qma4J9TudY',
        'DeQ8dPv6ReZNQ45NfiWwS5CchWpB2BVq1QMyNV8L2uSW'
    )
    and e.succeeded = true
    and decoded_accounts[13]:pubkey::string in (select mint_address from bags_minted_tokens)
