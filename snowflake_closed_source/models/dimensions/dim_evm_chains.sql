{{ config(snowflake_warehouse='COMMON') }}

select chain
from
    (
        values
            ('arbitrum'),
            ('avalanche'),
            ('base'),
            ('bsc'),
            ('ethereum'),
            ('polygon'),
            ('optimism'),
            ('celo')
    ) as t(chain)
