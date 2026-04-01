{{
    config(
        materialized="table",
        snowflake_warehouse="ETHEREUM",
        database="ethereum",
        schema="core",
        alias="ez_metrics_by_staking_entity",
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with stake_by_entity as (
    select
        date
        , entity as staking_entity
        , total_staked_eth as total_staked_native
    from {{ ref('fact_ethereum_stake_by_entity') }}
),

daily_totals as (
    select
        date
        , sum(total_staked_native) as network_total_staked
    from stake_by_entity
    group by date
)

select
    s.date
    , s.staking_entity
    , s.total_staked_native
    , s.total_staked_native / nullif(d.network_total_staked, 0) as pct_of_total
from stake_by_entity s
inner join daily_totals d
    on s.date = d.date
