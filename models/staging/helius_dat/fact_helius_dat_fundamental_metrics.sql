{{ config(materialized="table", snowflake_warehouse='HELIUS_DAT') }}

{{ build_dat_metrics('hsdt', 'solana') }}