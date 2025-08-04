{{ config(materialized="table") }}

{{ generate_l7d_score("fact_save_apy", "id") }}