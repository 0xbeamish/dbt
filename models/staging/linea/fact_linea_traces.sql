{{ config(materialized="incremental", unique_key="trace_id", snowflake_warehouse="ANALYTICS_XL") }}

{{ clean_goldsky_traces("linea") }}
