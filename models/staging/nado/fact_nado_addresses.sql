{{
    config(
        materialized="table",
        snowflake_warehouse='NADO'
    )
}}

with nado_contracts as (
    select
        '0xD218103918C19D0A10cf35300E4CfAfbD444c5fE' as address,
        'Clearinghouse' as name,
        'nado' as artemis_application_id,
        'ink' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type
)

select
    lower(address) as address,
    name,
    artemis_application_id,
    chain,
    is_token,
    is_fungible,
    type,
    current_timestamp() as last_updated
from nado_contracts
where address is not null
  and address != '0x0000000000000000000000000000000000000000'
