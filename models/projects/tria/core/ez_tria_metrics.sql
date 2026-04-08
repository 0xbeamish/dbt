-- Overall daily metrics for Tria card protocol (all chains/tokens combined).
-- DAU computed from fact_tria_transfers directly to avoid double-counting
-- users active across multiple chains/tokens.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRIA",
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

with tria_metrics as (
    select
        date,
        count(distinct from_address) as dau,
        count(*) as txns,
        sum(transfer_volume) as transfer_volume
    from {{ ref("fact_tria_transfers") }}
    group by 1
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'tria_metrics'
        ]
    ) }}
)

select
    date_spine.date,
    tria_metrics.dau,
    tria_metrics.txns,
    tria_metrics.transfer_volume,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join tria_metrics using (date)
where {{ filter_null_metrics(['tria_metrics']) }}
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
