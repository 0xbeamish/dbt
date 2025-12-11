{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_linea_liquidation_revenue",
    )
}}

{{aave_liquidation_revenue('linea', 'aave_v3', '0xc47b8C00b0f69a36fa203Ffeac0334874574a8Ac', 'v3')}}