{{ 
    config(
        materialized="table",
        snowflake_warehouse="NUBANK"
    )
}}

{{ build_equities_timeseries('NU', 'Three Months Ended') }}
