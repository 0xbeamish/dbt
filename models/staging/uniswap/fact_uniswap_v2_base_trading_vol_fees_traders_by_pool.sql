{{
    config(
        materialized="table",
    )
}}

{{
    fact_daily_uniswap_fork_trading_vol_fees_traders_by_pool(
        "base",
        "uniswap",
        "v2",
        "fact_uniswap_v2_base_dex_swaps"
    )
}}
