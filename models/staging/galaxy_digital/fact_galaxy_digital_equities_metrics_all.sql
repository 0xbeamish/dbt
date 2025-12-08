{{ 
    config(
        materialized="table",
        snowflake_warehouse="GALAXY_DIGITAL"
    )
}}

{{ build_equities_timeseries('GLXY', 'Three Months Ended', skip_scaling=true) }}
