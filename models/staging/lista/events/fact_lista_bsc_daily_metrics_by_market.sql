{{
    config(
        materialized="table",
        snowflake_warehouse="LISTA",
    )
}}

{{ morpho_daily_metrics_by_market('bsc', 'lista') }}