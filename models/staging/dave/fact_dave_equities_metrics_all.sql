{{ 
    config(
        materialized="table",
        snowflake_warehouse="DAVE"
    )
}}

{{ build_equities_timeseries('DAVE', 'Three Months Ended') }}
