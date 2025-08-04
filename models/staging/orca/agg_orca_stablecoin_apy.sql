{{ config(materialized="table") }}

{{ generate_l7d_score("fact_orca_apy", "id") }}