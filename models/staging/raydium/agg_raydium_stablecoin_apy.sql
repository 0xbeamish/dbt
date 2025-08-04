{{ config(materialized="table") }}

{{ generate_l7d_score("fact_raydium_apy", "id") }}