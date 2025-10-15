{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["date", "chain", "token"]
    )
}}

{{
    uniswap_v4_tvl_by_token(
        "0x06380c0e0912312b5150364b9dc4542ba0dbbc85", "avalanche", "0xB31f66AA3C1e785363F0875A1B74E27b85FD66c7"
    )
}}
