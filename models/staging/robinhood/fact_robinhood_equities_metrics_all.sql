{{ 
    config(
        materialized="table",
        snowflake_warehouse="ROBINHOOD"
    )
}}

{{ build_equities_timeseries('HOOD', 'Three Months Ended') }}
