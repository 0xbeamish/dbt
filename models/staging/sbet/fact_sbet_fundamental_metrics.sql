{{ config(
    materialized="table", 
    snowflake_warehouse='SBET',
    tags=["dat_fundamental_metrics"]
) }}

{{ build_dat_metrics('sbet', 'ethereum') }}