{{
    config(
        materialized='table',
        snowflake_warehouse='PUMPFUN',
        database='PUMPFUN',
        schema='core',
        alias='ez_metrics_by_product',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
 }}

with date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date between '2023-10-01' and (to_date(sysdate()) - 1)
)

, pumpswap_metrics as (
    select
        date,
        'pumpswap' as product,
        spot_dau,
        spot_txns,
        spot_volume,
        spot_fees as spot_protocol_fees,
        spot_lp_fees,
        creator_fee_usd
    from {{ ref('fact_pumpswap_metrics') }}
)
, pumpfun_metrics as (
    select
        date,
        'pumpfun' as product,
        launchpad_dau,
        launchpad_txns,
        launchpad_volume,
        launchpad_fees,
        launchpad_creator_fees
    from {{ ref('fact_pumpfun_metrics') }}
)

select
    ds.date,
    'pumpswap' as product,
    p.spot_dau as dau,
    p.spot_txns as txns,
    p.spot_volume as volume,
    p.spot_protocol_fees as fees,
    p.creator_fee_usd as creator_fees
from date_spine ds
left join pumpswap_metrics p using(date)

union all

select
    ds.date,
    'pumpfun' as product,
    f.launchpad_dau as dau,
    f.launchpad_txns as txns,
    f.launchpad_volume as volume,
    f.launchpad_fees as fees,
    f.launchpad_creator_fees as creator_fees
from date_spine ds
left join pumpfun_metrics f using(date)

order by date desc