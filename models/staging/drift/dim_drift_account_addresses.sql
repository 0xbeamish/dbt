{{ config(materialized="table", snowflake_warehouse='DRIFT') }}

select
    distinct account_address
from {{ ref('fact_solana_token_account_to_mint') }}
where lower(owner) = lower('JCNCMFXo5M5qwUPg2Utu1u6YWp3MbygxqBsBeXXJfrw') -- Drift Vault