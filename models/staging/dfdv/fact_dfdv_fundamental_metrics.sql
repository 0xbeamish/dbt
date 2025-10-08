{{ config(materialized="table", snowflake_warehouse='dfdv') }}

{{ build_dat_metrics('dfdv', 'solana') }}
