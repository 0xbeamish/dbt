{{ config(
    materialized="table", 
    snowflake_warehouse='BNC',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('bnc', 'binancecoin') }}