--depends_on {{ ref("fact_pangolin_avalanche_dex_swaps") }}
{{
    config(
        materialized="table",
        snowflake_warehouse="PANGOLIN",
    )
}}

-- Pangolin trading volume, fees, and unique traders by pool
-- Uses Uniswap V2 fork pattern for trading metrics

{{
    fact_daily_uniswap_fork_trading_vol_fees_traders_by_pool(
        "avalanche",
        "pangolin",
        "v2",
        "fact_pangolin_avalanche_dex_swaps"
    )
}}
