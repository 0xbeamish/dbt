{{ config(materialized="incremental", snowflake_warehouse="TRON", unique_key=["date"]) }}

{{ stablecoin_fees("tron") }}