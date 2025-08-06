{{
    config( 
        materialized="table",
        snowflake_warehouse="PANCAKESWAP_SM"
    )
}}

SELECT 
    '0x556B9306565093C855AEA9AE92A594704c2Cd59e' as address --MasterChef V3 Contract on Ethereum
    , NULL as name
    , 'pancakeswap' as artemis_application_id
    , 'ethereum' as chain
    , NULL as is_token
    , NULL as is_fungible
    , 'treasury' as type
    , SYSDATE() as last_updated