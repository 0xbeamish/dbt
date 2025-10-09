{{ config(materialized="table", snowflake_warehouse='CEP') }}

{{ build_dat_metrics('cep', 'bitcoin') }}