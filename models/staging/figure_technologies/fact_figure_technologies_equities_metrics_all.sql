{{ 
    config(
        materialized="table",
        snowflake_warehouse="FIGURE_TECHNOLOGIES"
    )
}}

{{ build_equities_timeseries('FIGR', 'Three Months Ended') }}
