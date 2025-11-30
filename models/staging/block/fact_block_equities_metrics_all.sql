{{ 
    config(
        materialized="table",
        snowflake_warehouse="BLOCK"
    )
}}

{{ build_equities_timeseries('XYZ', 'Three Months Ended') }}
