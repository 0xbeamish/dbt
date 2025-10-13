{{ config(
    materialized="table", 
    snowflake_warehouse='CEP',
    tags=["dat_fundamental_metrics"]
) }}

{{ build_dat_metrics('cep', 'bitcoin') }}