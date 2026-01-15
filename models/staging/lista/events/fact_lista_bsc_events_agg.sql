{{ config(
    materialized="table",
    snowflake_warehouse="LISTA",
) }}

{{ morpho_events_agg('bsc', 'lista') }}