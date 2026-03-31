{{ config(
    materialized="table", 
    snowflake_warehouse='BTBT',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('btbt', 'ethereum') }}
