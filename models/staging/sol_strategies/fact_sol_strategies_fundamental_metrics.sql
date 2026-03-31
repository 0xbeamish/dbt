{{ config(
    materialized="table", 
    snowflake_warehouse='SOL_STRATEGIES',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('stke', 'solana') }}
