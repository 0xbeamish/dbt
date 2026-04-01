{{
    config(
        materialized="table",
        snowflake_warehouse="ACROSS",
        database="across",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    bridge_volume as (
        select date, chain, inflow, outflow
        from {{ ref("fact_across_bridge_volume") }}
        
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=['bridge_volume'],
            column_name='chain'
        ) }}
    )

select
    date_spine.date,
    'across' as artemis_id,
    date_spine.chain,

    --Bridge Data
    inflow,
    outflow
from date_spine
left join bridge_volume using (date, chain)
