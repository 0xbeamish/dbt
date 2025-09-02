{{ config(materialized="table", snowflake_warehouse="DRIFT") }}

with dsol_holders as (
    select address
    from (values
            ('2FKGnMd1CEcJjRYc5Z8aNGuTKQtwq6nYYXgMJYvCQNye'), -- drift vote account
            ('4RjzgujRmdadbLjyh2L1Qn5ECsQ1qfjaapTfeWKYtsC3') -- drift dsol stake pool reserve account
        ) as s(address)
)

select 
    address,
    'dSOL Stake Account' as name,
    'drift' as artemis_application_id,
    'solana' as chain,
    null as is_token,
    null as is_fungible,
    'lst_pool' as type,
    TO_TIMESTAMP_NTZ('2025-09-02 14:00:00') as last_updated
from dsol_holders