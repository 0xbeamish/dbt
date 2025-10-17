{{config(materialized="table",snowflake_warehouse="WORLD_LIBERTY_FINANCIAL")}}

with foundation_wallets as (
    select address
    from (
        values
            ('0x74B4f6A2E579D730aAcb9dD23cfbbAEb95029583')
    ) as t(address)
)

SELECT 
    DISTINCT address
    , NULL as name
    , 'world_liberty_financial' as artemis_application_id
    , 'ethereum' as chain
    , NULL as is_token
    , NULL as is_fungible
    , 'pool' as type
    , SYSDATE()::TIMESTAMP_NTZ as last_updated
FROM foundation_wallets