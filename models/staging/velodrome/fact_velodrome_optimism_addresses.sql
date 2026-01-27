{{
    config(
        materialized='table',
        snowflake_warehouse='OPTIMISM_TVL_WH'
    )
}}

/*
Velodrome Pool Addresses for dim_global_labeled_addresses
- Must conform to required columns: address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated
- Pool addresses extracted from V1 and V2 factory events
*/

SELECT DISTINCT
    pool_address AS address,
    'Velodrome Pool' AS name,
    'velodrome' AS artemis_application_id,
    'optimism' AS chain,
    NULL AS is_token,
    NULL AS is_fungible,
    'pool' AS type,
    CURRENT_TIMESTAMP() AS last_updated
FROM {{ ref('fact_velodrome_optimism_pools') }}
WHERE pool_address IS NOT NULL
