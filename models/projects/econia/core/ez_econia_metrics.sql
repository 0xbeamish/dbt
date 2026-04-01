{{
    config(
        materialized='incremental',
        snowflake_warehouse='ECONIA',
        database='ECONIA',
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

with econia_tvl as (
    {{ get_defillama_protocol_tvl('econia') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'econia_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'econia' as artemis_id

    -- Standardized Metrics

    -- Usage Data
    , econia_tvl.tvl

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join econia_tvl using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())