{{
    config(
        materialized="incremental",
        snowflake_warehouse="SOCIETE_GENERALE",
        database="societe_generale",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

{{ get_stablecoin_metrics_by_issuer(('EURCV', 'USDCV'), 'societe_generale', backfill_date) }}

