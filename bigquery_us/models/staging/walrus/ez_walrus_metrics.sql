{{
    config(
        materialized="table",
        tags=["bitcoin-data"]
    )
}}

WITH date_spine AS (
    SELECT DISTINCT date
    FROM {{ref('fact_walrus_txns_dau_bigquery')}}
), 

tvl AS (
    SELECT 
        date,
        SUM(tvl / 1e9) as tvl
    FROM {{ref('fact_walrus_tvl_bigquery')}}
    GROUP BY 1
), 

dau AS (
    SELECT 
        date,
        SUM(dau) as dau
    FROM {{ref('fact_walrus_txns_dau_bigquery')}}
    GROUP BY 1
), 

txns AS (
    SELECT 
        date,
        SUM(txns) as txns
    FROM {{ref('fact_walrus_txns_dau_bigquery')}}
    GROUP BY 1
), 

fees AS (
    SELECT 
        date,
        SUM(fees / 1e9) as fees, 
        SUM(revenue / 1e9) as revenue
    FROM {{ref('fact_walrus_fees_bigquery')}}
    GROUP BY 1
), 

active_blobs AS (
    SELECT 
        certified_date AS date,
        COUNT(distinct blob_id) AS active_blobs
    FROM {{ref('fact_walrus_active_blobs_bigquery')}}
    GROUP BY 1
)

SELECT 
    date
    , coalesce(dau.dau, 0) as dau
    , coalesce(txns.txns, 0) as txns
    , coalesce(fees.fees, 0) as fees
    , coalesce(fees.revenue, 0) as revenue
    , coalesce(active_blobs.active_blobs, 0) as active_blobs
    -- Standardized Metrics

    --Crypto Metrics
    , coalesce(tvl.tvl, 0) as tvl

FROM date_spine
LEFT JOIN dau USING(date)
LEFT JOIN txns USING(date)
LEFT JOIN fees USING(date)
LEFT JOIN active_blobs USING(date)
LEFT JOIN tvl USING(date)
    
    