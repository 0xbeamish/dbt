{{config(
    materialized = 'table',
    snowflake_warehouse = 'FOOTBALLDOTFUN'
)}}


WITH fees AS (
    SELECT
     date,
     fees
    FROM {{ ref('fact_footballdotfun_fees') }}
),
dau AS (
    SELECT
     date,
     dau
    FROM {{ ref('fact_footballdotfun_dau') }}
),
txns AS (
    SELECT
     date,
     txns
    FROM {{ ref('fact_footballdotfun_txns') }}
),
tvl AS (
    SELECT
     date,
     tvl as tvl
    FROM {{ ref('fact_footballdotfun_tvl') }}
),
volume AS (
     SELECT 
     date,
     buy_usd,
     sell_usd,
     buy_usd + sell_usd as volume
    FROM {{ ref('fact_footballdotfun_volume') }}
)
SELECT 
    date, 
    fees.fees,
    dau.dau,
    txns.txns,
    tvl.tvl,
    volume.volume
FROM fees
LEFT JOIN dau using (date)
LEFT JOIN txns using (date)
LEFT JOIN tvl using (date)
LEFT JOIN volume using (date)
