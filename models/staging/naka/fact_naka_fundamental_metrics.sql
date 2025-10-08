{{ config(materialized="table", snowflake_warehouse='naka') }}

{{ build_dat_metrics('naka', 'bitcoin') }}
