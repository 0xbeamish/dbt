{{
    config(
        materialized="table",
        snowflake_warehouse="AETHIR",
    )
}}

with supply_data as (
    SELECT
        DATE_TRUNC('month', month)::date AS month_start,
        CIRCULATING_EXCLUDING_ECOSYSTEM AS circulating_supply_native
    FROM {{ source('MANUAL_STATIC_TABLES', 'aethir_monthly_supply_data') }}
)
, revenue_data as (
    select
        date,
        revenue
    from {{ ref("fact_aethir_revenue") }}
)

, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date between 
        '2024-06-11'
        and 
        (to_date(sysdate()))
)

, supply_daily AS (
    SELECT
        ds.date,
        sd.circulating_supply_native
    FROM date_spine ds
    LEFT JOIN supply_data sd
        ON DATE_TRUNC('month', ds.date) = sd.month_start
)
SELECT
    ds.date,
    42000000000 AS max_supply_native,
    42000000000 AS total_supply_native,
    42000000000 - 6300000000 AS outstanding_supply_native, -- Total supply minus entire ecosystem allocation
    COALESCE(sd.circulating_supply_native, 0) AS circulating_supply_native,
    COALESCE(rd.revenue, 0) AS revenue
FROM date_spine ds
LEFT JOIN supply_daily sd ON ds.date = sd.date
LEFT JOIN revenue_data rd ON ds.date = rd.date
ORDER BY ds.date


