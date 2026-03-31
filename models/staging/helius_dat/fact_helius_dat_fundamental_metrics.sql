{{ config(
    materialized="table", 
    snowflake_warehouse='HELIUS_DAT',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('hsdt', 'solana') }}