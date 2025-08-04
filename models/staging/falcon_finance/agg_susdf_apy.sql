{{ config(materialized="table") }}

{{ generate_l7d_score("fact_susdf_apy", "name") }}