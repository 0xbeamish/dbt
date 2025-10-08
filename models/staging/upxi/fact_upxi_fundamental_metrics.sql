{{ config(materialized="table") }}

{{ build_dat_metrics('upxi', 'solana') }}
