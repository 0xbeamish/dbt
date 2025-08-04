{{ config(materialized="table") }}

{{ generate_l7d_score("fact_vaults_fyi_apy", "id") }}
