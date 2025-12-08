{{ 
    config(
        materialized="table",
        snowflake_warehouse="CHARLES_SCHWAB"
    )
}}

{{ build_equities_timeseries('SCHW', 'Three Months Ended') }}
