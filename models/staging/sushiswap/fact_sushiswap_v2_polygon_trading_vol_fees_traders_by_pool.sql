--depends_on {{ ref("fact_sushiswap_v2_polygon_dex_swaps") }}
{{
    config(
        materialized="table",
        snowflake_warehouse="SUSHISWAP_SM",
    )
}}

{{
    fact_daily_uniswap_fork_trading_vol_fees_traders_by_pool(
        "polygon",
        "sushiswap",
        "v2",
        "fact_sushiswap_v2_polygon_dex_swaps"
    )
}}
