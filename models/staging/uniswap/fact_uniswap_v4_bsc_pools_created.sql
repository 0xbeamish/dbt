{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["block_timestamp", "chain", "pool_id"]
    )
}}

{{ uniswap_v4_pools_created("0x28e2ea090877bf75740558f6bfb36a5ffee9e9df", "bsc") }}
