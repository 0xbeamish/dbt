{{ config(materialized="table", snowflake_warehouse='SOL_STRATEGIES') }}

{{ build_dat_metrics('hodl', 'solana') }}
