{{ config(materialized="incremental", unique_key="trace_id", snowflake_warehouse="LINEA") }}

{{ clean_goldsky_traces("linea") }}
