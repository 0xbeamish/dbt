{{
    config(
        materialized = 'incremental',
        database = 'wisdomtree',
        schema = 'core',
        snowflake_warehouse = 'WISDOMTREE',
        alias = 'ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

SELECT
    date,
    sum(tokenized_market_cap_net_change) as tokenized_market_cap_net_change,
    sum(tokenized_market_cap) as tokenized_market_cap,
    -- timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
FROM {{ ref('ez_wisdomtree_metrics_by_chain') }}
WHERE true
{{ ez_metrics_incremental('date', backfill_date) }}
and date < to_date(sysdate())
GROUP BY 1