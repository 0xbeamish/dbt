{{
    config(
        materialized="table",
        snowflake_warehouse="PANGOLIN",
    )
}}

-- Pangolin Avalanche TVL by Pool
-- Factory: 0xefa94DE7a4656D787667C749f7E1223D71E9FD88
-- Uses Uniswap V2 fork pattern

{{
    fact_daily_uniswap_v2_fork_tvl_by_pool(
        "0xefa94DE7a4656D787667C749f7E1223D71E9FD88",
        "avalanche",
        "pangolin"
    )
}}
