{{
    config( 
        materialized="table",
        snowflake_warehouse="PANCAKESWAP_SM"
    )
}}

SELECT 
    '0xC6A2Db661D5a5690172d8eB0a7DEA2d3008665A3' as address --MasterChef V3 Contract on Base
    , NULL as name
    , 'pancakeswap' as artemis_application_id
    , 'base' as chain
    , NULL as is_token
    , NULL as is_fungible
    , 'treasury' as type
    , SYSDATE() as last_updated