{{
    config(
        materialized="incremental",
        snowflake_warehouse="NEUROWEB",
        database="neuroweb",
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

with
    fundamental_data as (
        select
            date,
            txns,
            daa,
            fees_native,
            fees_usd
        from {{ ref("fact_neuroweb_fundamental_metrics") }}
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
                'fundamental_data'
            ]
        ) }}
    )

select
    date_spine.date
    , fundamental_data.txns
    , fundamental_data.daa as dau
    , coalesce(fundamental_data.fees_native, 0) as fees_native
    , coalesce(fundamental_data.fees_usd, 0) as fees
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
