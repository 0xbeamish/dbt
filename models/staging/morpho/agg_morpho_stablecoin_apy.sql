{{ config(materialized="table") }}

{{ generate_l7d_score("fact_morpho_apy", "id") }}