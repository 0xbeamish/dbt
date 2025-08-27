{{ config(materialized="table", snowflake_warehouse="KAMINO") }}

select
    account_address as address
    , 'Kamino Reserve Liquidity Supply' as name
    , 'kamino' as artemis_application_id
    , 'solana' as chain
    , null as is_token
    , null as is_fungible
    , 'spot_pool' as type
    , TO_TIMESTAMP_NTZ('2025-08-27 04:00:00') as last_updated
from {{ref("dim_kamino_account_addresses")}}
