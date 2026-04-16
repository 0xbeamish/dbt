{{
    config(
        materialized='table',
        snowflake_warehouse='MAPLE',
    )
}}
WITH agg_tvl AS (
    SELECT
        date,
        pool_name,
        pool_id,
        asset,
        outstanding_usd AS tvl,
        NULL AS outstanding_supply
    FROM {{ ref('fact_maple_v1_tvl') }}
    UNION ALL
    SELECT
        date,
        pool_name,
        pool_id,
        asset,
        tvl,
        outstanding AS outstanding_supply
    FROM {{ ref('fact_maple_tvl_dune') }}
),

base AS (
    SELECT
        date::date AS date,
        pool_name,
        pool_id,
        asset,
        SUM(tvl) AS tvl,
        SUM(outstanding_supply) AS outstanding_supply
    FROM agg_tvl
    GROUP BY 1, 2, 3, 4
),

{# Per-loan on-chain outstanding, filtered to external borrower loans only.
   Replaces Dune outstanding_supply where available (OTL pools from 2023-06+). #}
external_outstanding AS (
    SELECT
        date,
        pool_name,
        SUM(outstanding) AS external_outstanding
    FROM {{ ref('fact_maple_outstanding_by_loan_type') }}
    WHERE loan_type = 'external'
    GROUP BY 1, 2
)

SELECT
    b.date,
    b.pool_name,
    b.pool_id,
    b.asset,
    b.tvl,
    COALESCE(eo.external_outstanding, b.outstanding_supply) AS outstanding_supply
FROM base b
LEFT JOIN external_outstanding eo
    ON b.date = eo.date AND b.pool_name = eo.pool_name
ORDER BY b.date DESC, b.pool_name