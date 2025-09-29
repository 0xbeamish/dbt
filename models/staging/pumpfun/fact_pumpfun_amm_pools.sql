{{ config(materialized="table", snowflake_warehouse="PUMPFUN") }}

select
    account_address as address
    , 'Pumpfun AMM Pools' as name
    , 'pumpfun' as artemis_application_id
    , 'solana' as chain
    , null as is_token
    , null as is_fungible
    , 'amm_pool' as type
    , TO_TIMESTAMP_NTZ('2025-08-28 16:00:00') as last_updated
from {{ ref('dim_pumpfun_account_addresses') }}