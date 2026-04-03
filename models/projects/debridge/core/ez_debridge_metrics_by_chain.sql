{{ config(
    materialized="table",
    snowflake_warehouse="DEBRIDGE",
    database="DEBRIDGE",
    schema="core",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    alias="ez_metrics_by_chain"
) }}
with
    bridge_volume as (
        select date, chain, inflow, outflow, fees
        from {{ ref("fact_debridge_fundamental_metrics_by_chain") }}
        
    )
, date_spine as (
    {{ custom_date_spine(ctes_list=['bridge_volume'], column_name='chain') }}
)
select
    date_spine.date
    , 'debridge' as artemis_id
    , date_spine.chain

    -- Standardized Metrics

    -- Usage Data
    , bridge_volume.inflow
    , bridge_volume.outflow
    , bridge_volume.fees

from date_spine
left join bridge_volume using (date, chain)
