{{ config(materialized="table", snowflake_warehouse="UNISWAP_TVL_SM") }}

{{
    fact_daily_uniswap_v2_fork_tvl_by_pool(
        "0x8909Dc15e40173Ff4699343b6eB8132c65e18eC6", "base", "uniswap"
    )
}}
