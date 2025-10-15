{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["date", "chain", "token"]
    )
}}

{{
    uniswap_v4_tvl_by_token(
        "0x498581FF718922C3F8E6A244956AF099B2652B2B", "base", "0x4200000000000000000000000000000000000006"
    )
}}
