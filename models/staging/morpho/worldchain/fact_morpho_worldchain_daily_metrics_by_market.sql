{{
    config(
        materialized="table",
        snowflake_warehouse="MORPHO",
    )
}}

{{ morpho_daily_metrics_by_market('worldchain', 'morpho') }}