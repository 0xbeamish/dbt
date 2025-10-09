{{ config(materialized="table", snowflake_warehouse='FGNX') }}

{{ build_dat_metrics('fgnx', 'ethereum') }}
