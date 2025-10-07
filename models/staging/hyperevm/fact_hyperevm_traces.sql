{{ config(materialized="incremental", unique_key="trace_id", snowflake_warehouse="HYPEREVM") }}

{{ clean_goldsky_traces("hyperevm") }}
