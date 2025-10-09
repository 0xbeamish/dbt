{{ config(materialized="table", snowflake_warehouse='SBET') }}

{{ build_dat_metrics('sbet', 'ethereum') }}
