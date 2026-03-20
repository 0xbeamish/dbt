{{ config(materialized="incremental", incremental_strategy="merge", unique_key=["date", "pool", "token_0", "token_1"], snowflake_warehouse="UNISWAP_TVL_SM",
        enabled=false,) }}
{{
    fact_daily_uniswap_v3_fork_tvl_by_pool(
        "0x792edAdE80af5fC680d96a2eD80A44247D2Cf6Fd", "blast", "uniswap"
    )
}}
