{{
    config(
        materialized="table",
        snowflake_warehouse="PARADEX",
    )
}}

WITH tvl as (
    SELECT
        "date" as date,
        "tvl" as tvl
    FROM {{source('PROD_LANDING', 'raw_paradex_tvl')}}
),
volume as (
    SELECT
        "date" as date,
        "perp_volume" as perp_volume
    FROM {{source('PROD_LANDING', 'raw_paradex_daily_volumes')}}
),
dau as (
    SELECT
        "date" as date,
        "dau" as perp_dau
    FROM {{source('PROD_LANDING', 'raw_paradex_dau')}}
),
fees as (
    SELECT
        "date" as date,
        "total_fees" as perp_fees
    FROM {{source('PROD_LANDING', 'raw_paradex_fees')}}
),
txns as (
    SELECT
        "date" as date,
        "trades" as perp_txns
    FROM {{source('PROD_LANDING', 'raw_paradex_trades')}}
),
orders as (
    SELECT
        "date" as date,
        "orders" as perp_orders
    FROM {{source('PROD_LANDING', 'raw_paradex_orders')}}
),
liquidations as (
    SELECT
        "date" as date,
        SUM("liquidations") as perp_liquidations
    FROM {{source('PROD_LANDING', 'raw_paradex_liquidations')}}
    group by 1
),
open_interest as (
    SELECT
        "date" as date,
        SUM("open_interest") as open_interest
    FROM {{source('PROD_LANDING', 'raw_paradex_open_interest')}}
    group by 1
),
date_spine as (
    SELECT
        date as date
    FROM {{ ref("dim_date_spine") }}
    WHERE date between (select min(date) from volume) and sysdate()
)
SELECT 
    date_spine.date,
    tvl.tvl,
    volume.perp_volume,
    dau.perp_dau,
    fees.perp_fees,
    txns.perp_txns,
    orders.perp_orders,
    liquidations.perp_liquidations,
    open_interest.open_interest
FROM date_spine
left join tvl using(date)
left join volume using(date)
left join dau using(date)
left join fees using(date)
left join txns using(date)
left join orders using(date)
left join liquidations using(date)
left join open_interest using(date)
