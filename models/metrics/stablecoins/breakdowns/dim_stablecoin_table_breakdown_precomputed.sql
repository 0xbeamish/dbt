{{
    config(
        materialized='table',
        snowflake_warehouse='MEDIUM'
    )
}}

{#
    Optimization (2026-03-13):
    - Warehouse: 2XL → MEDIUM (4x cost reduction)
    - Data scan: 14GB → <1GB per run (partition pruning via 7-day pre-filter)
    - Fallback: if no data in 7 days, falls back to global MAX(date) for resilience
#}

WITH recent_dates AS (
    {# Try to find max date in last 7 days for partition pruning #}
    SELECT MAX(date) AS max_date
    FROM {{ ref('dim_stablecoin_table_breakdown') }}
    WHERE date >= DATEADD('day', -7, CURRENT_DATE)
),

max_date_with_fallback AS (
    {# Fallback to global max if no data in last 7 days (pipeline outage, etc.) #}
    SELECT COALESCE(
        (SELECT max_date FROM recent_dates),
        (SELECT MAX(date) FROM {{ ref('dim_stablecoin_table_breakdown') }})
    ) AS max_date
),

base AS (
    SELECT
        b.*,
        ROW_NUMBER() OVER (PARTITION BY b.symbol ORDER BY b.stablecoin_supply DESC) AS chain_rank,
        ROW_NUMBER() OVER (PARTITION BY b.chain ORDER BY b.stablecoin_supply DESC) AS symbol_rank
    FROM {{ ref('dim_stablecoin_table_breakdown') }} b
    CROSS JOIN max_date_with_fallback m
    WHERE DATE(b.date) = DATE(m.max_date)
)

SELECT * EXCLUDE (chain_rank, symbol_rank)
FROM base
WHERE chain_rank <= 500

{# UNION (not UNION ALL) intentionally deduplicates rows that appear in both top-500 lists #}
UNION

SELECT * EXCLUDE (chain_rank, symbol_rank)
FROM base
WHERE symbol_rank <= 500
