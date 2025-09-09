{{
    config( 
        snowflake_warehouse="ETHENA",
    )
}}


with reserve_contract as (
    select address
    from (
        values
            ('0x2B5AB59163a6e93b4486f6055D33CA4a115Dd4D5') -- Ethena Reserve Fund
    ) as t(address)
)

SELECT 
    DISTINCT address
    , NULL as name
    , 'ethena' as artemis_application_id
    , 'ethereum' as chain
    , NULL as is_token
    , NULL as is_fungible
    , 'pool' as type
    , SYSDATE()::TIMESTAMP_NTZ as last_updated
FROM reserve_contract