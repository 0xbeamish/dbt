{{ config(materialized="incremental", incremental_strategy="merge", snowflake_warehouse="ETHEREUM", unique_key=["date"]) }}

{{ stablecoin_fees("ethereum") }}