{{ 
    config(
        materialized="table",
        snowflake_warehouse="SOFI"
    )
}}

{{ build_equities_timeseries('SOFI', 'Three Months Ended') }}
