{{
    config(
        materialized='table',
        snowflake_warehouse='EULER'
    )
}}

with base as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref('fact_euler_arbitrum_rpc_data'),
                ref('fact_euler_avalanche_rpc_data'),
                ref('fact_euler_base_rpc_data'),
                ref('fact_euler_berachain_rpc_data'),
                ref('fact_euler_bsc_rpc_data'),
                ref('fact_euler_ethereum_rpc_data'),
                ref('fact_euler_linea_rpc_data'),
                ref('fact_euler_monad_rpc_data'),
                ref('fact_euler_plasma_rpc_data'),
                ref('fact_euler_sonic_rpc_data'),
                ref('fact_euler_unichain_rpc_data'),
            ]
        )
    }}
)
select * from base