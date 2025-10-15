{{
    config(
        materialized="incremental",
        unique_key=["block_timestamp", "chain", "pool_id"],
        snowflake_warehouse="UNISWAP_SM"
    )
}}

{{ uniswap_v4_pools_created("0x9a13f98cb987694c9f086b1f5eb990eea8264ec3", "optimism") }}