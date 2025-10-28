{{ config(
    materialized="table", 
    snowflake_warehouse='hyperliquid_strategies',
    tags=["dat_fundamental_metrics"]
) }}

{{ build_dat_metrics('sonn', 'hyperliquid') }}
