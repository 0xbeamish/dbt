{{ config(materialized="table", snowflake_warehouse='sbet') }}

{{ build_dat_metrics('sbet', 'ethereum') }}
