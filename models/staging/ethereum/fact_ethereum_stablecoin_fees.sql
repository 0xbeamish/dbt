{{ config(materialized="incremental", snowflake_warehouse="ETHEREUM", unique_key=["date"]) }}

{{ stablecoin_fees("ethereum") }}