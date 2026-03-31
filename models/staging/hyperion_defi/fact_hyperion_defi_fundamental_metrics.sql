{{ config(
    materialized="table", 
    snowflake_warehouse='hyperion_defi',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('hypd', 'hyperliquid') }}
