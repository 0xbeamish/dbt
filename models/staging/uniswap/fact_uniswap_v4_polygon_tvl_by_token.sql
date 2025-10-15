{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["date", "chain", "token"]
    )
}}

{{
    uniswap_v4_tvl_by_token(
        "0x67366782805870060151383f4bbff9dab53e5cd6", "polygon", "0x0d500B1d8E8eF31E21C99d1Db9A6444d3ADf1270"
    )
}}
