
{{ config(
    materialized="table",
    snowflake_warehouse="USDT0",
    database="USDT0",
    schema="core",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    alias="ez_metrics_by_chain"
) }}

with
    src_bridge_volume as (
        select date, source_chain as chain, sum(amount_usd) as outflow
        from {{ ref("fact_usdt0_flows") }}
        where source_chain is not null
        group by date, chain
    ),
    dst_bridge_volume as (
        select date, destination_chain as chain, sum(amount_usd) as inflow
        from {{ ref("fact_usdt0_flows") }}
        where destination_chain is not null
        group by date, chain
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'src_bridge_volume',
                'dst_bridge_volume'
            ],
            column_name='chain'
        ) }}
    )
select
    date_spine.date,
    'usdt0' as app,
    'Bridge' as category,
    date_spine.chain,
    coalesce(src_bridge_volume.outflow, 0) as outflow,
    coalesce(dst_bridge_volume.inflow, 0) as inflow
from date_spine
left join src_bridge_volume using (date, chain)
left join dst_bridge_volume using (date, chain)
