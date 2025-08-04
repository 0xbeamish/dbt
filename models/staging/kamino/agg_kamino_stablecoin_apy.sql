{{ config(materialized="table") }}

{{ generate_l7d_score("fact_kamino_vaults_apy", "id") }}
union all
{{ generate_l7d_score("fact_kamino_lending_apy", "id") }}