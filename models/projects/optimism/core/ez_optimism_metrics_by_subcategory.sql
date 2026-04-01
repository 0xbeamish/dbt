-- depends_on {{ ref("fact_optimism_transactions_v2") }}
{{
    config(
        materialized="incremental",
        unique_key=["date", "category", "sub_category"],
        snowflake_warehouse="optimism_md",
        database="optimism",
        schema="core",
        alias="ez_metrics_by_subcategory",
        incremental_predicates = [
            "DBT_INTERNAL_DEST.date >= dateadd(day, -5, sysdate())"
        ],
        tags=["ai_agent_enabled", "production"]
    )
}}

{{ get_fundamental_data_for_chain_by_subcategory("optimism", "v2") }}
