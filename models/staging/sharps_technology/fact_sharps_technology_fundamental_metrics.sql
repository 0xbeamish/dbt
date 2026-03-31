{{ config(
    materialized="table", 
    snowflake_warehouse='sharps_technology',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('stss', 'solana') }}
