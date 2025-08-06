{{
    config( 
        materialized="table",
        snowflake_warehouse="PANCAKESWAP_SM"
    )
}}

SELECT 
    '0x5e09ACf80C0296740eC5d6F643005a4ef8DaA694' as address --MasterChef V3 Contract on Arbitrurm
    , NULL as name
    , 'pancakeswap' as artemis_application_id
    , 'arbitrum' as chain
    , NULL as is_token
    , NULL as is_fungible
    , 'treasury' as type
    , SYSDATE() as last_updated