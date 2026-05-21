-- depends_on {{ ref("fact_optimism_transactions_v2") }}
{{
    config(
        materialized="table",
        snowflake_warehouse="optimism_md",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        tags=["ai_agent_enabled", "production"]
    )
}}

{{ get_fundamental_data_for_chain_by_application("optimism", "v2") }}
