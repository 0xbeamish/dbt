{{
    config(
        materialized = 'incremental',
        database = 'franklin_templeton',
        schema = 'core',
        snowflake_warehouse = 'FRANKLIN_TEMPLETON',
        alias = 'ez_metrics',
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

SELECT
    date
    , 'franklin_templeton' as artemis_id

    -- Standardized Metrics
    , sum(tokenized_market_cap_net_change) as tokenized_market_cap_net_change
    , sum(tokenized_market_cap) as tokenized_market_cap

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM {{ ref('ez_franklin_templeton_metrics_by_chain') }}
where true
{{ ez_metrics_incremental('date', backfill_date) }}
and date < to_date(sysdate())
GROUP BY 1