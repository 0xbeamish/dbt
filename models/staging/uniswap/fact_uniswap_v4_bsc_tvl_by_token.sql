{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["date", "chain", "token"]
    )
}}

{{
    uniswap_v4_tvl_by_token(
        "0x28e2ea090877bf75740558f6bfb36a5ffee9e9df", "bsc", "0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c"
    )
}}
