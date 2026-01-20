{{
    config(
        materialized="table",
        snowflake_warehouse="QUICKSWAP"
    )
}}

-- Filter out known spam/inflated TVL pools
-- LGNS/DAI pool (0x882df4b0fb50a229c3b4124eb18c759911485bfb) excluded due to suspected wash trading
with base_tvl as (
    {{
        fact_daily_uniswap_v2_fork_tvl_by_pool(
            "0x5757371414417b8C6CAad45bAeF941aBc7d3Ab32", "polygon", "quickswap"
        )
    }}
)

select *
from base_tvl
where lower(pool) not in (
    '0x882df4b0fb50a229c3b4124eb18c759911485bfb'  -- LGNS/DAI spam pool
)
