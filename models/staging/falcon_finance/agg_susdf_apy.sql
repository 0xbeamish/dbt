{{ config(materialized="table", snowflake_warehouse='FALCON_FINANCE') }}

{{ generate_l7d_score("fact_susdf_apy", "name") }}