-- Overall daily metrics for Cypher card protocol (all chains/tokens combined).
-- Metrics: dau, txns, transfer_volume. Sourced from agg_cypher_daily_metrics.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="CYPHER",
        database="RESULTS",
        schema="EZ_METRICS",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with cypher_metrics as (
    select
        date,
        sum(dau) as dau,
        sum(txns) as txns,
        sum(transfer_volume) as transfer_volume
    from {{ ref("agg_cypher_daily_metrics") }}
    group by 1
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'cypher_metrics'
        ]
    ) }}
)

select
    date_spine.date,
    cypher_metrics.dau,
    cypher_metrics.txns,
    cypher_metrics.transfer_volume,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join cypher_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
