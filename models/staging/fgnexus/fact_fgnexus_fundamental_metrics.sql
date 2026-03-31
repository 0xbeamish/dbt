{{ config(
    materialized="table", 
    snowflake_warehouse='FGNX',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('fgnx', 'ethereum') }}
