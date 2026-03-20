{{ config(materialized="incremental", incremental_strategy="merge", unique_key=["date", "pool", "token_0", "token_1"], snowflake_warehouse="UNISWAP_TVL_SM") }}


{{
    fact_daily_uniswap_v3_fork_tvl_by_pool(
        "0x740b1c1de25031C31FF4fC9A62f554A55cdC1baD", "avalanche", "uniswap"
    )
}}
