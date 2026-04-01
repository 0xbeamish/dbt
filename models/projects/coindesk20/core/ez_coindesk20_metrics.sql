{{
    config(
        materialized="incremental",
        snowflake_warehouse="COINDESK_20",
        database="COINDESK_20",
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

with coindesk_price as (
    select
        date
        , price
    from {{ ref("fact_coindesk20_price") }}
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'coindesk_price'
        ]
    ) }}
)

select
    date_spine.date
    , coindesk_price.price
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join coindesk_price using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())