{{
    config( 
        snowflake_warehouse="MAPLE",
    )
}}


with all_migration_accounts as (
    select address as migration_account
    from (
        values
            ('0x9c9499edD0cd2dCBc3C9Dd5070bAf54777AD8F2C') -- Syrup: Migrator 
    ) as t(address)
)

SELECT 
    DISTINCT migration_account as address
    , NULL as name
    , 'maple' as artemis_application_id
    , 'ethereum' as chain
    , NULL as is_token
    , NULL as is_fungible
    , 'pool' as type
    , SYSDATE()::TIMESTAMP_NTZ as last_updated
FROM all_migration_accounts