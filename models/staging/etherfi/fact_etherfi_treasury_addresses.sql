{{
    config(
        materialized="table",
        snowflake_warehouse="ETHERFI",
    )
}}

with treasury_addresses as (
    select address
    from (
        values
            ('0x7D4bBE471369a066186c18bAF33622796A08d5Cd'), 
            ('0x7A6A41F353B3002751d94118aA7f4935dA39bB53'), 
            ('0x5f0E7A424d306e9E310be4f5Bb347216e473Ae55'), 
            ('0xD022d6bb8B6C1C357ec77D930Dc6A0aD40FFC90b')
    ) as t(address)
)

SELECT 
    DISTINCT address
    , NULL as name
    , 'etherfi' as artemis_application_id
    , 'ethereum' as chain
    , NULL as is_token
    , NULL as is_fungible
    , 'treasury' as type
    , SYSDATE()::TIMESTAMP_NTZ as last_updated
FROM treasury_addresses