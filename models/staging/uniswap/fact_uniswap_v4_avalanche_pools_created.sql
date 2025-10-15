{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["block_timestamp", "chain", "pool_id"]
    )
}}

{{ uniswap_v4_pools_created("0x06380c0e0912312b5150364b9dc4542ba0dbbc85", "avalanche") }}
