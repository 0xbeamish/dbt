{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["date", "chain", "token"]
    )
}}

{{
    uniswap_v4_tvl_by_token(
        "0x9a13f98cb987694c9f086b1f5eb990eea8264ec3", "optimism", "0x4200000000000000000000000000000000000006"
    )
}}
