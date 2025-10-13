{{ config(
    materialized="table", 
    snowflake_warehouse='FORWARD_INDUSTRIES',
    tags=["dat_fundamental_metrics"]
) }}

{{ build_dat_metrics('ford', 'solana') }}