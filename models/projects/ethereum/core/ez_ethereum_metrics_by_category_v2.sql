-- depends_on {{ ref("ez_ethereum_metrics_by_subcategory") }}
{{
    config(
        materialized="incremental",
        unique_key=["date", "category"],
        snowflake_warehouse="ETHEREUM_LG",
        database="ethereum",
        schema="core",
        alias="ez_metrics_by_category_v2",
        tags=["ai_agent_enabled", "production"]
    )
}}

{{ get_fundamental_data_for_chain_by_category_v2("ethereum") }}
