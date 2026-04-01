{{
    config(
        materialized="incremental",
        snowflake_warehouse="RAINBOW_BRIDGE",
        database="rainbow_bridge",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    bridge_volume as (
        select date, bridge_volume
        from {{ ref("fact_rainbow_bridge_bridge_volume") }}
        where chain is null
    ),
    bridge_flows as (
        select date, SUM(inflow) as inflow, SUM(outflow) as outflow
        from {{ ref("fact_rainbow_bridge_bridge_volume") }}
        where chain is not null
        group by 1
    ),
    bridge_dau as (
        select date, bridge_dau
        from {{ ref("fact_rainbow_bridge_bridge_dau") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'bridge_volume',
                'bridge_flows',
                'bridge_dau'
            ]
        ) }}
    )
select
    date_spine.date
    , 'rainbow_bridge' as artemis_id
    
    -- Usage Metrics
    , bridge_volume.bridge_volume
    , bridge_dau.bridge_dau
    , bridge_flows.inflow
    , bridge_flows.outflow

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join bridge_volume using (date)
left join bridge_dau using (date)
left join bridge_flows using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
