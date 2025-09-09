{{ config(materialized="table", snowflake_warehouse="MARINADE_LG") }}

with msol_holders as (
    select
        distinct (inner_instruction:instructions[0]:parsed:info:stakeAccount::string) as address
    from {{ source('SOLANA_FLIPSIDE', 'fact_events') }} e
    where lower(program_id) = lower('MarBmsSgKXdrN1egZf5sqe1TMai9K1rChYNDJgjq7aD')
    and contains(instruction:accounts, 'Anv3XE7e5saNdm16MU6bniYS59Mpv7DzQXHAhxJUmAKW')
    and address is not null
    union
    select address
    from (values
            ('Du3Ysj1wKbxPKkuPPnvzQLQh8oMSVifs3jGZjJWXFmHN'), -- marinade reserve PDA
            ('UefNb6z6yvArqe4cJHTXCqStRsKmWhGxnZzuHbikP5Q') -- marinade SOL leg account
        ) as s(address)
)

select 
    address,
    'mSOL Stake Account' as name,
    'marinade' as artemis_application_id,
    'solana' as chain,
    null as is_token,
    null as is_fungible,
    'lst_pool' as type,
    TO_TIMESTAMP_NTZ('2025-08-29 17:00:00') as last_updated
from msol_holders