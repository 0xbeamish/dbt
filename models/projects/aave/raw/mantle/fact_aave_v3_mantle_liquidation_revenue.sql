{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v3_mantle_liquidation_revenue",
    )
}}

{{aave_liquidation_revenue('mantle', 'aave_v3', '0x458F293454fE0d67EC0655f3672301301DD51422', 'v3')}}