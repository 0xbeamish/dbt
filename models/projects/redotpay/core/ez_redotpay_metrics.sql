{{
    config(
        materialized="incremental",
        snowflake_warehouse="REDOTPAY",
        database="RESULTS",
        schema="EZ_METRICS",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics", "ai_agent_enabled"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with redotpay_metrics as (
    select
        date,
        sum(daa) as daa,
        sum(txn_count) as txn_count,
        sum(transfer_volume) as transfer_volume
    from {{ ref("agg_redotpay_daily_metrics") }}
    group by 1
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'redotpay_metrics'
        ]
    ) }}
)

select
    date_spine.date,
    redotpay_metrics.daa,
    redotpay_metrics.txn_count,
    redotpay_metrics.transfer_volume,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join redotpay_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
