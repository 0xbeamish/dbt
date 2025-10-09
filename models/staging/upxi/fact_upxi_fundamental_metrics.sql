{{ config(materialized="table", snowflake_warehouse='UPXI') }}

{{ build_dat_metrics('upxi', 'solana') }}