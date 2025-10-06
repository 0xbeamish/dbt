{{ config(materialized="incremental", incremental_strategy="merge", snowflake_warehouse="BASE", unique_key=["date"]) }}

{{ stablecoin_fees("base") }}