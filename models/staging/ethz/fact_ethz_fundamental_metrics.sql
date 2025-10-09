{{ config(materialized="table", snowflake_warehouse='ETHZ') }}

{{ build_dat_metrics('ethz', 'ethereum') }}
