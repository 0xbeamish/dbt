{{ config(materialized="table", snowflake_warehouse='FORWARD_INDUSTRIES') }}

{{ build_dat_metrics('ford', 'solana') }}