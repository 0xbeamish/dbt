{{ config(
    materialized="table", 
    snowflake_warehouse='NAKA',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('naka', 'bitcoin') }}
