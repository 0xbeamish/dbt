{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MARINADE_LG",
        unique_key="address"
    ) 
}}

with msol_holders as (
    select
        distinct (inner_instruction:instructions[0]:parsed:info:stakeAccount::string) as address
    from {{ source('SOLANA_FLIPSIDE', 'fact_events') }} e
    where lower(program_id) = lower('MarBmsSgKXdrN1egZf5sqe1TMai9K1rChYNDJgjq7aD')
    and contains(instruction:accounts, 'Anv3XE7e5saNdm16MU6bniYS59Mpv7DzQXHAhxJUmAKW')
    and address is not null
    {% if is_incremental() %}
        and block_timestamp >= (
            select greatest(
                dateadd('day', -1, max(last_updated)),
                dateadd('day', -3, current_date)
            )
            from {{ this }}
        )
    {% endif %}
    union
    -- These addresses are always included so that max(last_updated) advances
    -- on every run, keeping the incremental lookback window current.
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
    SYSDATE() as last_updated
from msol_holders
