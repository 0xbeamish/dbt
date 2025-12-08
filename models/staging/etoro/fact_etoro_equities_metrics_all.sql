{{ 
    config(
        materialized="table",
        snowflake_warehouse="ETORO"
    )
}}

{{ build_equities_timeseries('ETORO', 'Three Months Ended') }}
