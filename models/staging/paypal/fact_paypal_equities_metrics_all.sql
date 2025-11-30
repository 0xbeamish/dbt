{{ 
    config(
        materialized="table",
        snowflake_warehouse="PAYPAL"
    )
}}

{{ build_equities_timeseries('PYPL', 'Three Months Ended') }}
