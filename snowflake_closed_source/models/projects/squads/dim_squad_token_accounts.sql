{{config(materialized="table", snowflake_warehouse="SQUADS")}}

-- INNER JOIN: only 0.15% of vaults have token accounts. LEFT JOIN produced 44M null rows
-- that downstream (stablecoin_balances) already discarded via its own INNER JOIN.
select distinct
    vault_address
    , program_id
    , product
    , squads.account_address as squad_address
    , tao.account_address as token_account
from {{ref("dim_squads_address_tags")}} squads
inner join {{ source('SOLANA_FLIPSIDE', 'fact_token_account_owners') }} tao on squads.vault_address = owner
