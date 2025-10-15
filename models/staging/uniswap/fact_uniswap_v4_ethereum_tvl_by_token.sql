{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        unique_key=["date", "chain", "token"]
    )
}}

{{
    uniswap_v4_tvl_by_token(
        "0x000000000004444c5dc75cB358380D2e3dE08A90", "ethereum", "0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2"
    )
}}
