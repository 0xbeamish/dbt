{{ config(materialized="table", snowflake_warehouse='NAKA') }}

{{ build_dat_metrics('naka', 'bitcoin') }}
