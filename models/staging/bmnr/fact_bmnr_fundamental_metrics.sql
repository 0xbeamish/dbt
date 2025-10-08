{{ config(materialized="table", snowflake_warehouse='BMNR') }}

{{ build_dat_metrics('bmnr', 'ethereum') }}
