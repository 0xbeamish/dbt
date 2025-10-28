{{
    config(
        materialized="table",
        snowflake_warehouse="THESANDBOX"
    )
}}
-- Unioned tables require columns: address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated

with base as (
    select
        '0x8FFA64FB50559c3Ff09a1022b84B2c5233ed8068' as address
    union all
    select
        '0x5f5B8942aE6325227d5d82e5759E837271Fa2a67'
    union all
    select
        '0x2F2456953A2cBc21fdE058D33fb2aD8D59E72A35'
    union all
    select
        '0x07d2601739709C25FE0AfD50EC961BA589311Ca'
)
select
    address,
    NULL as name,
    'thesandbox' as artemis_application_id,
    'ethereum' as chain,
    NULL as is_token,
    NULL as is_fungible,
    'treasury' as type,
    current_timestamp() as last_updated
from base   