{{config(
    materialized = 'table',
    snowflake_warehouse = 'HEAVEN'
)}}


WITH fees_and_volume AS (
    SELECT
     date,
     total_volume_usd,
     usd_fees
    FROM {{ ref('fact_heaven_fees_and_volume') }}
),
coins_minted AS (
    SELECT
     date,
     tokens_created
    FROM {{ ref('fact_heaven_coins_minted') }}
),
dau AS (
    SELECT
     date,
     active_wallets
    FROM {{ ref('fact_heaven_dau') }}
),
buybacks AS (
    SELECT
     date,
     total_amount
    FROM {{ ref('fact_heaven_buybacks') }}
),
burns AS (
     SELECT 
     date,
     light_burned
    FROM {{ ref('fact_heaven_burns') }}
)
SELECT 
    date, 
    total_volume_usd as spot_volume,
    usd_fees as fees,
    c.tokens_created as coins_minted,
    d.active_wallets as dau,
    bb.total_amount as buybacks_native,
    b.light_burned as burns_native
FROM fees_and_volume
LEFT JOIN coins_minted c using (date)
LEFT JOIN dau d using (date)
LEFT JOIN buybacks bb using (date)
LEFT JOIN burns b using (date)