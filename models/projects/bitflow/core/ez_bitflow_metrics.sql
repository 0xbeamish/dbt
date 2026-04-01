{{
    config(
        materialized='incremental',
        snowflake_warehouse='BITFLOW',
        database='BITFLOW',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with bitflow_tvl as (
    {{ get_defillama_protocol_tvl('bitflow') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'bitflow_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'bitflow' as artemis_id
    , 'Defillama' as source

    -- Standardized Metrics
    , bitflow_tvl.tvl

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join bitflow_tvl using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
