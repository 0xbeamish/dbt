{{ config(materialized="table", snowflake_warehouse='BTBT') }}

{{ build_dat_metrics('btbt', 'ethereum') }}
