{{
    config(
        materialized="incremental",
        snowflake_warehouse="GNOSISPAY",
        database="gnosispay",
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
        enabled=false,
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with gnosispay_transfers as (
    select
        date::date as date,
        sum(transfer_volume) as transfer_volume
    from {{ ref('fact_gnosispay_transfers') }}
    group by 1
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'gnosispay_transfers'
        ]
    ) }}
)

select
    date_spine.date,
    gnosispay_transfers.transfer_volume,
    -- timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join gnosispay_transfers using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())