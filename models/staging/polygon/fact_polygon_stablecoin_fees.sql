{{ config(materialized="incremental", snowflake_warehouse="POLYGON", unique_key=["date"]) }}

{{ stablecoin_fees("polygon") }}