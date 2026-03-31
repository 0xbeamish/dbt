{{ config(
    materialized="table", 
    snowflake_warehouse='BMNR',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('bmnr', 'ethereum') }}