{{ config(materialized="table", snowflake_warehouse='ETHM') }}

{{ build_dat_metrics('ethm', 'ethereum') }}
