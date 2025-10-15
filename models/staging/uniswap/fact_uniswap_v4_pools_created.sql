{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'UNISWAP_SM'
    )
}}

with unioned_pools as (
{{
    dbt_utils.union_relations(
        relations = [
            ref('fact_uniswap_v4_arbitrum_pools_created'),
            ref('fact_uniswap_v4_avalanche_pools_created'),
            ref('fact_uniswap_v4_base_pools_created'),
            ref('fact_uniswap_v4_bsc_pools_created'),
            ref('fact_uniswap_v4_ethereum_pools_created'),
            ref('fact_uniswap_v4_optimism_pools_created'),
            ref('fact_uniswap_v4_polygon_pools_created')
        ]
    )
}}
)

select * from unioned_pools

