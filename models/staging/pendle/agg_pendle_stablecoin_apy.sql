{{ config(materialized="table") }}

{{ generate_l7d_score("fact_pendle_apy", "id") }}