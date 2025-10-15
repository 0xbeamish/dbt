{{
    config(
        materialized='table',
        snowflake_warehouse='UNISWAP_SM',
    )
}}

With metrics as (
    SELECT 
        date,
        SUM(volume) as volume,
        SUM(fees) as fees,
        SUM(dau) as dau,
        SUM(txns) as txns
    FROM {{ ref('fact_uniswap_v4_volume_and_fees') }}
    group by 1
)
, tvl as (
    SELECT 
        date,
        SUM(tvl) as tvl
    FROM {{ ref('fact_uniswap_v4_tvl') }}
    group by 1
)
SELECT 
    metrics.date,
    metrics.volume,
    metrics.fees,
    metrics.dau,
    metrics.txns,
    tvl.tvl as tvl
FROM metrics
LEFT JOIN tvl USING (date)