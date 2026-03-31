{{ config(
    materialized="table", 
    snowflake_warehouse='UPXI',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('upxi', 'solana') }}