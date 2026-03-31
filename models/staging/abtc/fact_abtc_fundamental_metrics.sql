{{ config(
    materialized="table", 
    snowflake_warehouse='abtc',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('abtc', 'bitcoin') }}