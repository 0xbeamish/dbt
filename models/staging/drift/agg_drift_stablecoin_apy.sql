{{ config(materialized="table") }}

{{ generate_l7d_score("fact_drift_insurance_vault_apy", "id") }}
union all
{{ generate_l7d_score("fact_drift_lending_apy", "id") }}