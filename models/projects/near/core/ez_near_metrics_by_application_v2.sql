-- depends_on: {{ ref('fact_near_transactions_v2') }}
{{
    config(
        materialized="table",
        unique_key="tx_hash",
        snowflake_warehouse="NEAR",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        tags=["ai_agent_enabled", "production"]
    )
}}

{{ get_fundamental_data_for_chain_by_application("near", "v2") }}
