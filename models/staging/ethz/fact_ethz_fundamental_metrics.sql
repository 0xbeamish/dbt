{{ config(
    materialized="table", 
    snowflake_warehouse='ETHZ',
    tags=["dat_fundamental_metrics"]
) }}

{{ build_dat_metrics('ethz', 'ethereum') }}
