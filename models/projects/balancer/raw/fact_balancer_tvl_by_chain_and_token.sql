{{
    config(
        materialized='table',
        snowflake_warehouse='BALANCER',
        database='BALANCER',
        schema='raw',
        alias='fact_balancer_tvl_by_chain_and_token'
    )
}}

with all_tvl_by_chain_and_token as (
    SELECT * FROM {{ ref('fact_balancer_v2_ethereum_tvl_by_pool_and_token') }}
    UNION ALL
    SELECT * FROM {{ ref('fact_balancer_v2_arbitrum_tvl_by_pool_and_token') }}
    UNION ALL
    SELECT * FROM {{ ref('fact_balancer_v2_polygon_tvl_by_pool_and_token') }}
    UNION ALL
    SELECT * FROM {{ ref('fact_balancer_v2_gnosis_tvl_by_pool_and_token') }}
    UNION ALL
    SELECT * FROM {{ ref('fact_balancer_v1_tvl') }}
)

select
    date,
    chain,
    version,
    pool_address,
    token_address,
    token,
    token_balance,
    token_price,
    tvl_token_adjusted as amount_usd
from all_tvl_by_chain_and_token
WHERE TRUE
        and not (token_address  = '0xfe459828c90c0ba4bc8b42f5c5d44f316700b430' and amount_usd > 1e9) -- BBS token creating outliers