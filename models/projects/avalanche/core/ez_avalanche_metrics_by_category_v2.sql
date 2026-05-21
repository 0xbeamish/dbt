-- depends_on {{ ref("ez_avalanche_metrics_by_subcategory") }}
{{
    config(
        materialized="incremental",
        unique_key=["date", "category"],
        snowflake_warehouse="AVALANCHE_MD",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        incremental_predicates = [
            "DBT_INTERNAL_DEST.date >= dateadd(day, -5, sysdate())"
        ],
        tags=["ai_agent_enabled", "production"]
    )
}}

{{ get_fundamental_data_for_chain_by_category_v2("avalanche") }}
