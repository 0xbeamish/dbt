{{
    config(
        materialized="incremental",
        snowflake_warehouse="HOLYHELD",
        database="holyheld",
        schema="core",
        alias="ez_metrics",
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

with holyheld_transfers as (
    select
        date::date as date,
        sum(transfer_volume) as transfer_volume
    from {{ ref("fact_holyheld_transfers") }}
    group by 1
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'holyheld_transfers'
        ]
    ) }}
)

select
    date_spine.date,
    holyheld_transfers.transfer_volume,
    -- timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join holyheld_transfers using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())