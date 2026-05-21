{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date", "address"],
        snowflake_warehouse="CHAINLINK",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ forward_filled_token_balances("ethereum", "0x514910771af9ca656af840dff83e8264ecf986ca") }}
