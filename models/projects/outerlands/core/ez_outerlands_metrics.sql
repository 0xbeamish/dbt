{{
    config(
        materialized="incremental",
        database="outerlands",
        snowflake_warehouse="OUTERLANDS",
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

with outerlands_data as (
    SELECT date, cumulative_index_value as price
    FROM {{ ref('fact_outerlands_fundamental_index_performance') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'outerlands_data'
        ]
    ) }}
)

SELECT
    date_spine.date
    , outerlands_data.price
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join outerlands_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())