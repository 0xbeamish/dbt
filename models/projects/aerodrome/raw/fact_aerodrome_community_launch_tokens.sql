{{
    config(
        materialized='table',
        snowflake_warehouse='X_SMALL',
        database='aerodrome',
        schema='raw',
        alias='fact_aerodrome_community_launch_tokens'
    )
}}

select symbol, contract_address, decimals
from
    (
        values
              ('SYND', '0x11dc28d01984079b7efe7763b533e6ed9e3722b9', 18)
            , ('MEZO', '0x8e4cbbcc33db6c0a18561fde1f6ba35906d4848b', 18)
            , ('AORA', '0x6e84030fa86ebf585e3e18fe557e5612f7e93bff', 18)
    ) as results(symbol, contract_address, decimals)