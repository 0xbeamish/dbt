{{ config(materialized="incremental", incremental_strategy="merge", snowflake_warehouse="TRON", unique_key=["date"]) }}

{{ stablecoin_fees("tron") }}