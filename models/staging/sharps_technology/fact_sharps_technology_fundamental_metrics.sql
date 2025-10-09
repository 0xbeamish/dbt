{{ config(materialized="table", snowflake_warehouse='sharps_technology') }}

{{ build_dat_metrics('stss', 'solana') }}
