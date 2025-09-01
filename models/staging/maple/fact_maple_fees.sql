{{
    config(
        materialized='table',
        snowflake_warehouse='MAPLE'
    )
}}

SELECT
    date
    , pool_id
    , pool_name
    , asset
    , interest_fee_native
    , delegate_management_fee_native 
    , platform_management_fee_native 
    , delegate_service_fee_native
    , platform_service_fee_native 
    , interest_fee
    , delegate_management_fee
    , platform_management_fee
    , delegate_service_fee
    , platform_service_fee
FROM {{ ref('fact_maple_interest_v2') }}
UNION ALL
SELECT
    DATE(block_timestamp) AS date
    , pool_id
    , pool_name
    , asset
    , interest_to_lps_native AS interest_fee_native
    , NULL AS delegate_management_fee_native 
    , NULL AS platform_management_fee_native 
    , NULL AS delegate_service_fee_native
    , NULL AS platform_service_fee_native 
    , interest_to_lps_usd AS interest_fee
    , NULL AS delegate_management_fee
    , NULL AS platform_management_fee  
    , NULL AS delegate_service_fee
    , NULL AS platform_service_fee
FROM {{ ref('fact_maple_interest_v1') }}