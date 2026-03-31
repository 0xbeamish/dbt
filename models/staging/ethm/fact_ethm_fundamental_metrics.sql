{{ config(
    materialized="table", 
    snowflake_warehouse='ETHM',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('ethm', 'ethereum', use_intrinio_fallback=true) }}
