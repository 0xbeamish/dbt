{{ 
    config(
        materialized="table",
        snowflake_warehouse="CIRCLE"
    )
}}

{{ build_equities_timeseries('CRCL', 'Three Months Ended') }}
