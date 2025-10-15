{{
    config(
        materialized="incremental",
        unique_key=["block_timestamp", "chain", "pool_id"],
        snowflake_warehouse="UNISWAP_SM"
    )
}}

{{ uniswap_v4_pools_created( "0x67366782805870060151383f4bbff9dab53e5cd6", "polygon") }}