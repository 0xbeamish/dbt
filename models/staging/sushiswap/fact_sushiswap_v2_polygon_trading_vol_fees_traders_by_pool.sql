--depends_on {{ ref("fact_sushiswap_v2_polygon_dex_swaps") }}
{{
    config(
        materialized="incremental",
        unique_key=["date", "pool"],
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
{% if is_incremental() %}
    WHERE block_timestamp::date >= (SELECT MAX(date) - INTERVAL '3 days' FROM {{ this }})
{% endif %}
