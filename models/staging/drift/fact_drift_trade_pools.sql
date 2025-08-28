{{ config(materialized="table", snowflake_warehouse="DRIFT") }}

select
    account_address as address
    , 'Drift Trade Vault' as name
    , 'drift' as artemis_application_id
    , 'solana' as chain
    , null as is_token
    , null as is_fungible
    , 'spot_pool' as type
    , TO_TIMESTAMP_NTZ('2025-08-28 06:00:00') as last_updated
from {{ ref('dim_drift_account_addresses') }}