{{ config(materialized="incremental", snowflake_warehouse="BSC", unique_key=["from_address", "raw_date"]) }}

{{ fact_daily_sleep("bsc") }}
