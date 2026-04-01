{{
    config(
        materialized="table",
        snowflake_warehouse="HOLDSTATION",
        database="holdstation",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}


with
    zk_sync_volume_data as (
        select date, trading_volume, chain
        from {{ ref("fact_holdstation_trading_volume") }}
    ),
    bera_trading_volume_data as (
        select date, perp_volume, chain
        from {{ ref("fact_holdstation_bera_perp_volume") }}
    ),
    agg_volume_data as (
        select date, chain, sum(trading_volume) as perp_volume
        from zk_sync_volume_data
        group by date, chain
        union all
        select date, chain, sum(perp_volume) as perp_volume
        from bera_trading_volume_data
        group by date, chain
    ),
    unique_traders_data as (
        select date, unique_traders, chain
        from {{ ref("fact_holdstation_unique_traders") }}
    ), 
    date_chain_spine AS (
        SELECT
            date
            , chain
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (SELECT DISTINCT chain FROM agg_volume_data) 
        WHERE date >= (SELECT MIN(date) FROM agg_volume_data)
        AND date < to_date(sysdate())
    )
select
    dcs.date
    , 'holdstation' as artemis_id
    , dcs.chain
    -- standardize metrics
    , ad.perp_volume
    , utd.unique_traders as perp_dau
from date_chain_spine dcs
left join agg_volume_data ad using(date, chain)
left join unique_traders_data utd using(date, chain)