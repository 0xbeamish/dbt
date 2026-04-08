-- Overall daily metrics for Solayer card protocol.
-- Metrics: dau, txns, transfer_volume. DAU computed from fact_solayer_transfers directly
-- to avoid double-counting users active across multiple tokens.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="SOLAYER",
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

with solayer_metrics as (
    select
        date,
        count(distinct from_address) as dau,
        count(*) as txns,
        sum(transfer_volume) as transfer_volume
    from {{ ref("fact_solayer_transfers") }}
    group by 1
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'solayer_metrics'
        ]
    ) }}
)

select
    date_spine.date,
    solayer_metrics.dau,
    solayer_metrics.txns,
    solayer_metrics.transfer_volume,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join solayer_metrics
    on date_spine.date = solayer_metrics.date
where {{ filter_null_metrics(['solayer_metrics']) }}
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
