{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        database="ethereum",
        schema="core",
        alias="ez_stablecoin_metrics_by_address_with_labels",
        snowflake_warehouse="STABLECOIN_V2_LG_2",
        on_schema_change="append_new_columns",
        cluster_by=["date", "artemis_application_id"],
        incremental_predicates = ["DBT_INTERNAL_DEST.date >= dateadd(day, -35, sysdate())"],
        tags=["ai_agent_enabled", "production"]
    )
}}

{% set contract_address = var('contract_address', "") %} 

{{stablecoin_metrics_automatic_labels("ethereum", contract_address) }}