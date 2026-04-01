-- depends_on: {{ ref("ez_tron_metrics_by_subcategory") }}
{{
    config(
        materialized="incremental",
        unique_key=["date", "category"],
        snowflake_warehouse="TRON_LG",
        database="tron",
        schema="core",
        alias="ez_metrics_by_category_v2",
        incremental_predicates = [
            "DBT_INTERNAL_DEST.date >= dateadd(day, -5, sysdate())"
        ],
        tags=["ai_agent_enabled", "production"]
    )
}}

with fundamental_data as (
    {{ get_fundamental_data_for_chain_by_category_v2("tron") }}
)
select
    *,
    gas_usd as revenue
from fundamental_data
