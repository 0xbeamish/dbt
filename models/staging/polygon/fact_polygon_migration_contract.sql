{{
    config( 
        materialized="table",
        snowflake_warehouse="POLYGON"
    )
}}

SELECT 
    '0x29e7DF7b6A1B2b07b731457f499E1696c60E2C4e' as address --Migration Contract for MATIC to POL on Ethereum
    , NULL as name
    , 'polygon' as artemis_application_id
    , 'ethereum' as chain
    , NULL as is_token
    , NULL as is_fungible
    , 'pool' as type
    , SYSDATE()::TIMESTAMP_NTZ as last_updated