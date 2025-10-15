{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["block_timestamp", "chain", "pool_id"]
    )
}}

{{ uniswap_v4_pools_created("0x000000000004444c5dc75cB358380D2e3dE08A90", "ethereum") }}
