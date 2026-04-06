-- Overall daily metrics for Holyheld card protocol (all chains/tokens combined).
-- Metrics: dau, txns, transfer_volume. DAU computed from fact_holyheld_transfers directly
-- to avoid double-counting users active across multiple chains/tokens.
{{
    config(
        materialized="incremental",
        snowflake_warehouse="HOLYHELD",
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

with holyheld_metrics as (
    -- Compute DAU directly from fact table to avoid double-counting users
    -- active across multiple chains/tokens in the same day
    select
        date,
        count(distinct from_address) as dau,
        count(*) as txns,
        sum(transfer_volume) as transfer_volume
    from {{ ref("fact_holyheld_transfers") }}
    group by 1
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'holyheld_metrics'
        ]
    ) }}
)

select
    date_spine.date,
    holyheld_metrics.dau,
    holyheld_metrics.txns,
    holyheld_metrics.transfer_volume,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join holyheld_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
