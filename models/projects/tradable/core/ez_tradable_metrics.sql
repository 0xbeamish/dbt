{{
    config(
        materialized="incremental",
        snowflake_warehouse="TRADABLE",
        database="tradable",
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

with hardcoded_data as (
    select
        to_date('2025-11-30') as date,
        2086821352.23 as lending_loans
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'hardcoded_data'
        ]
    ) }}
)

select
    date_spine.date
    , 'tradable' as artemis_id
    , hardcoded_data.lending_loans
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join hardcoded_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
