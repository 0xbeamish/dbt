-- depends_on {{ ref("fact_ethereum_block_producers_silver") }}
{{
    config(
        materialized="view",
        snowflake_warehouse="ETHEREUM_XS",
        database="ethereum",
        schema="core",
        alias="ez_block_metrics_by_block_producers",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with block_data as (
    select date, chain, builder, builder_name, censors, blocks_produced
    from {{ ref("fact_ethereum_block_producers_silver") }}
)
, date_spine as (
    select
        d.date
        , dims.chain
        , dims.builder
    from {{ ref('dim_date_spine') }} d
    cross join (select distinct chain, builder from block_data) dims
    where d.date >= (select min(date) from block_data)
    and d.date < to_date(sysdate())
)

select
    date_spine.date
    , date_spine.chain
    , date_spine.builder
    , block_data.builder_name
    , block_data.censors
    , block_data.blocks_produced
from date_spine
left join block_data using (date, chain, builder)
