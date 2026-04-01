{{
    config(
        materialized="incremental",
        snowflake_warehouse="Dolomite",
        database="dolomite",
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

with defillama_tvl as (
    {{ get_defillama_protocol_tvl("dolomite") }}
)
, date_spine as (
    SELECT date
    FROM {{ ref("dim_date_spine") }}
    where date between (select min(date) from defillama_tvl) and to_date(sysdate())
)
select
    ds.date,
    'dolomite' as artemis_id,
    coalesce(defillama_tvl.tvl, 0) as tvl,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine ds
left join defillama_tvl using(date)
where true
{{ ez_metrics_incremental("ds.date", backfill_date) }}
and ds.date < to_date(sysdate())
