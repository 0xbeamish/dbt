{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["block_timestamp", "chain", "pool_id"]
    )
}}

{{ uniswap_v4_pools_created("0x498581ff718922c3f8e6a244956af099b2652b2b", "base") }}