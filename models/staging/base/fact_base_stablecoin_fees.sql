{{ config(materialized="incremental", snowflake_warehouse="BASE", unique_key=["date"]) }}

{{ stablecoin_fees("base") }}