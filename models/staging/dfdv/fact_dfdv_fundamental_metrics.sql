{{ config(materialized="table", snowflake_warehouse='DFDV') }}

{{ build_dat_metrics('dfdv', 'solana') }}
