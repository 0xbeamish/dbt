{{ config(materialized="incremental", incremental_strategy="merge", unique_key=["date", "pool", "token_0", "token_1"], snowflake_warehouse="UNISWAP_TVL_SM") }}

{{
    fact_daily_uniswap_v3_fork_tvl_by_pool(
        "0xdB1d10011AD0Ff90774D0C6Bb92e5C5c8b4461F7", "bsc", "uniswap"
    )
}}