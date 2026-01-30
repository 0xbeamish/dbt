{{
    config(
        materialized="table",
        snowflake_warehouse="PANGOLIN",
    )
}}

-- Pangolin DEX swaps on Avalanche
-- Individual swap transactions for analysis

{{
    fact_uniswap_v2_fork_dex_swaps(
        "0xefa94DE7a4656D787667C749f7E1223D71E9FD88",
        "avalanche",
        (),
        "pangolin",
        3000
    )
}}
