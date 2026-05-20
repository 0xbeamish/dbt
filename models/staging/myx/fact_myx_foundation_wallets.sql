{{config(enabled=false,materialized="table",snowflake_warehouse="MYX")}}

with reserve_contract as (
    select address
    from (
        values
            ('0x8f0eb8903aaE4D170aaFb84f5FDb3805008Ab439'), 
            ('0xc496112F0bf7eFd4dE232C35868FE76A8522D590'), 
            ('0x301EF741F128be4D0667009993D3d7480988774D'), 
            ('0xB4f86d4bE76980C9a689058089ab8b81E53f233f'), 
            ('0xc79862ff7a82FE7F4535fE88ebA931A7127fdfC7'), 
            ('0xf7744B385B464812E22dd46976d9fD9946D13BA1'), 
            ('0x387BBF140f1dF8d16830f6d30CA2F3244f6b6433'), 
            ('0x085DA9BdFd5AFA33d64477aB6Cff980E54eF4AF6'), 
            ('0x97F5240EF6fe8baBF9F1f625D0560Ffe4003Ab0c'),  
            ('0x692f50987D469Dd53d82E1F32700a290d78d694c') 
    ) as t(address)
)

SELECT 
    DISTINCT address
    , NULL as name
    , 'myx' as artemis_application_id
    , 'bsc' as chain
    , NULL as is_token
    , NULL as is_fungible
    , 'pool' as type
    , SYSDATE()::TIMESTAMP_NTZ as last_updated
FROM reserve_contract