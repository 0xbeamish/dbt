{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["block_timestamp", "chain", "pool_id"]
    )
}}

{{ uniswap_v4_pools_created("0x360e68faccca8ca495c1b759fd9eee466db9fb32", "arbitrum") }}