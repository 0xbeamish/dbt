{{ config(materialized="table", snowflake_warehouse='BTCS') }}

{{ build_dat_metrics('btcs', 'ethereum') }}
