{{
    config( 
        materialized="table",
        snowflake_warehouse="PANCAKESWAP_SM"
    )
}}

SELECT 
    '0x5692DB8177a81A6c6afc8084C2976C9933EC1bAB' as address --Voting Escrow contract on BSC
    , NULL as name
    , 'pancakeswap' as artemis_application_id
    , 'bsc' as chain
    , NULL as is_token
    , NULL as is_fungible
    , 'pool' as type
    , SYSDATE()::TIMESTAMP_NTZ as last_updated