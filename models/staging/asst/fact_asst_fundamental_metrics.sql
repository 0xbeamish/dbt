{{ config(
    materialized="table", 
    snowflake_warehouse='asst',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('asst', 'bitcoin') }}