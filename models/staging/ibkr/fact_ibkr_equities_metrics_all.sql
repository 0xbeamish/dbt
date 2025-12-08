{{ 
    config(
        materialized="table",
        snowflake_warehouse="IBKR"
    )
}}

{{ build_equities_timeseries('IBKR', 'Three Months Ended') }}
