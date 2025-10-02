{{ config(materialized="incremental", unique_key="trace_id", snowflake_warehouse="PLASMA") }}

{{ clean_goldsky_traces("plasma") }}
