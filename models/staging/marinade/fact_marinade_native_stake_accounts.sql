{{ 
    config(
        materialized="incremental",
        snowflake_warehouse="MARINADE_LG",
        unique_key="address"
    ) 
}}

with native_stake as (
    select
        distinct (inner_instruction:instructions[0]:parsed:info:stakeAccount::string) as address
    from {{ source('SOLANA_FLIPSIDE', 'fact_events') }} e
    where lower(program_id) = lower('mnspJQyF1KdDEs5c6YJPocYdY1esBgVQFufM2dY9oDk') -- marinade native proxy
    and (
        contains(instruction:accounts, 'stWirqFCf2Uts1JBL1Jsd3r6VBWhgnpdPxCTe1MFjrq') -- marinade native 2
        or contains(instruction:accounts, 'ex9CfkBZZd6Nv9XdnoDmmB45ymbu4arXVk7g5pWnt3N') -- marinade native 1
        )
    and address is not null
    {% if is_incremental() %}
        and block_timestamp >= (select greatest(dateadd('day', -1, max(last_updated)), dateadd('day', -3, current_timestamp())) from {{ this }})
    {% endif %}
)

select
    address,
    'Marinade Native Staking Account' as name,
    'marinade' as artemis_application_id,
    'solana' as chain,
    null as is_token,
    null as is_fungible,
    'native_staking_pool' as type,
    sysdate() as last_updated
from native_stake