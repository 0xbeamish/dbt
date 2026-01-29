{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        incremental_strategy="merge",
        snowflake_warehouse="STARGATE_MD",
    )
}}


{{forward_filled_token_balances(
    'polygon',
    '0x2F6F07CDcf3588944Bf4C42aC74ff24bF56e7590'
)}}