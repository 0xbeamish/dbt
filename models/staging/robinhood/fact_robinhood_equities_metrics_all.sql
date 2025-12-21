{{ 
    config(
        materialized="table",
        snowflake_warehouse="ROBINHOOD"
    )
}}

{% set metric_start_dates = var('equities_metric_start_dates', {}).get('HOOD', {'gold_subscribers_in_000': '2023-01-01'}) %}

{{ build_equities_timeseries('HOOD', 'Three Months Ended', metric_start_dates=metric_start_dates) }}
