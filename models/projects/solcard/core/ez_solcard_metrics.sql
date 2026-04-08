-- Overall daily metrics for SolCard protocol.
-- Metrics: dau, txns, transfer_volume. DAU computed from fact_solcard_transfers directly.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="SOLCARD",
        database="RESULTS",
        schema="EZ_METRICS",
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

with solcard_metrics as (
    select
        date,
        count(distinct from_address) as dau,
        count(*) as txns,
        sum(transfer_volume) as transfer_volume
    from {{ ref("fact_solcard_transfers") }}
    group by 1
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'solcard_metrics'
        ]
    ) }}
)

select
    date_spine.date,
    solcard_metrics.dau,
    solcard_metrics.txns,
    solcard_metrics.transfer_volume,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join solcard_metrics
    on date_spine.date = solcard_metrics.date
where {{ filter_null_metrics(['solcard_metrics']) }}
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
