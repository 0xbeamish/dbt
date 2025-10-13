{{ 
    config(
        materialized="table"
        , snowflake_warehouse="SAROS"
    ) 
}}

with saros_amm_defillama as (
    select 
        f.date
        , fees
        , tvl
        , dex_volumes
        , 'Saros AMM' as type
    from pc_dbt_db.prod.fact_defillama_protocol_fees  f
    join pc_dbt_db.prod.fact_defillama_protocol_tvls t
        on  f.defillama_protocol_id = t.defillama_protocol_id
        and f.date = t.date
    join pc_dbt_db.prod.fact_defillama_protocol_dex_volumes d
        on  f.defillama_protocol_id = d.defillama_protocol_id
        and f.date = d.date
    where f.defillama_protocol_id = 1262 -- Saros AMM
    order by f.date desc
)
, saros_dlmm_defillama as (
    select 
        f.date
        , fees
        , tvl
        , dex_volumes
        , 'Saros DLMM' as type
    from pc_dbt_db.prod.fact_defillama_protocol_fees  f
    join pc_dbt_db.prod.fact_defillama_protocol_tvls t
        on  f.defillama_protocol_id = t.defillama_protocol_id
        and f.date = t.date
    join pc_dbt_db.prod.fact_defillama_protocol_dex_volumes d
        on  f.defillama_protocol_id = d.defillama_protocol_id
        and f.date = d.date
    where f.defillama_protocol_id = 6250 -- Saros DLMM
    order by f.date desc
)
, defillama_data as (
    select * from saros_amm_defillama
    union all
    select * from saros_dlmm_defillama
)
, saros_amm_stats as (
    select
        date
        , sum(fee24h_usd) as fees
        , sum(vol24h_usd) as volume
        , sum(tvl_usd) as tvl
        , 'Saros AMM' as type
    from {{ ref("fact_saros_amm_stats") }}
    group by date
)
, saros_dlmm_stats as (
    select
        date
        , sum(fees_24h_usd) as fees
        , sum(volume_24h_usd) as volume
        , sum(total_liquidity_usd) as tvl
        , 'Saros DLMM' as type
    from {{ ref("fact_saros_dlmm_stats") }}
    group by date
)
, saros_stats as (
    select * from saros_amm_stats
    union all
    select * from saros_dlmm_stats
)
, defillama_fallback as (
    select d.*
    from defillama_data d
    where not exists (
        select 1
        from saros_stats s
        where s.date = d.date and s.type = d.type
    )
)
, saros_stats_defillama as (
    select * from saros_stats
    union all
    select * from defillama_fallback
)

select
    date
    , type
    , fees
    , volume
    , tvl
from saros_stats_defillama
