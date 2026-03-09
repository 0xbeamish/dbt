{{ config(materialized="table", snowflake_warehouse="STABLECOIN_APY_SMALL") }}

{{ generate_l7d_score("fact_vaults_fyi_apy", "id") }}
