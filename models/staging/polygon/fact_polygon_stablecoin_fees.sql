{{ config(materialized="incremental", incremental_strategy="merge", snowflake_warehouse="POLYGON", unique_key=["date"]) }}

{{ stablecoin_fees("polygon") }}