{{ config(
    materialized="table", 
    snowflake_warehouse='BTCS',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('btcs', 'ethereum') }}
