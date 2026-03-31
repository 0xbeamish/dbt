{{ config(
    materialized="table", 
    snowflake_warehouse='BSTR',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('cepo', 'bitcoin', use_intrinio_fallback=true) }}