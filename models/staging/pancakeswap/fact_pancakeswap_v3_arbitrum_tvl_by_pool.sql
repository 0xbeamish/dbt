{{ config(materialized="incremental", incremental_strategy="merge", unique_key=["date", "pool", "token_0", "token_1"]) }}

{{
    fact_daily_uniswap_v3_fork_tvl_by_pool(
        "0x0BFbCF9fa4f9C56B0F40a671Ad40E0805A091865", "arbitrum", "pancakeswap"
    )
}}
