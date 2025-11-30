{{ 
    config(
        materialized="table",
        snowflake_warehouse="COINBASE"
    )
}}

{{ build_equities_timeseries('COIN', 'Three Months Ended') }}
