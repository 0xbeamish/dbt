{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["date", "chain", "token"]
    )
}}

{{
    uniswap_v4_tvl_by_token(
        "0x360e68faccca8ca495c1b759fd9eee466db9fb32", "arbitrum", "0x82aF49447D8a07e3bd95BD0d56f35241523fBab1"
    )
}}
