{{ config(
    materialized="table", 
    snowflake_warehouse='DFDV',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('dfdv', 'solana') }}
