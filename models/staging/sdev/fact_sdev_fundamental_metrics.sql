{{ config(
    materialized="table",
    snowflake_warehouse='SDEV',
    tags=["dat_fundamental_metrics"],
    group="dat_fundamental_metrics",
) }}

{{ build_dat_metrics('sdev', 'sky') }}
