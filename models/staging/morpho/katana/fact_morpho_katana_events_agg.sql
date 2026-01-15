{{ config(
    materialized="table",
    snowflake_warehouse="MORPHO",
) }}

{{ morpho_events_agg('katana', 'morpho') }}