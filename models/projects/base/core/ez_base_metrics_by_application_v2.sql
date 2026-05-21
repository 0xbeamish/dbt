-- depends_on {{ ref("fact_base_transactions_v2") }}
{{
    config(
        materialized="table",
        snowflake_warehouse="base_md",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        tags=["ai_agent_enabled", "production"]
    )
}}

{{ get_fundamental_data_for_chain_by_application("base", "v2") }}
