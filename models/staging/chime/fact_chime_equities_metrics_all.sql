{{ 
    config(
        materialized="table",
        snowflake_warehouse="CHIME"
    )
}}

{{ build_equities_timeseries('CHYM', 'Three Months Ended') }}
