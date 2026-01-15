{{ config(
    materialized="table",
    snowflake_warehouse="MORPHO",
) }}

{{ morpho_events_agg('hyperevm', 'morpho') }}