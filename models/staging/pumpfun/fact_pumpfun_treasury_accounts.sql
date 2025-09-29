{{
    config( 
        materialized="table",
        snowflake_warehouse="PUMPFUN"
    )
}}


with all_treasury_accounts as (
    select address as treasury_account
    from (
        values
            ('G8CcfRffqZWHSAQJXLDfwbAkGE95SddUqVXnTrL4kqjm')
    ) as t(address)
)

select 
    treasury_account as address
    , 'Pumpfun Treasury' as name
    , 'pumpfun' as artemis_application_id
    , 'solana' as chain
    , null as is_token
    , null as is_fungible
    , 'treasury_pool' as type
    , sysdate()::timestamp_ntz as last_updated
FROM all_treasury_accounts