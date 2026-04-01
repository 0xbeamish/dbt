{{
    config(
        materialized="table",
        snowflake_warehouse="CYPHER",
        database="CYPHER",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with cypher_transfers as (
    select
        date::date as date,
        chain,
        sum(transfer_volume) as transfer_volume
    from {{ ref("fact_cypher_transfers") }}
    group by 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
        'cypher_transfers'
    ], column_name='chain') }}
)
select
    date_spine.date,
    date_spine.chain,
    cypher_transfers.transfer_volume
from date_spine
left join cypher_transfers using (date, chain)