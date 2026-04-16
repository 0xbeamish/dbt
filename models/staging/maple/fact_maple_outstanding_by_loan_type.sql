{{
    config(
        materialized='table',
        snowflake_warehouse='MAPLE',
    )
}}

{# Reconstructs daily outstanding by loan type using on-chain per-loan
   principal deltas joined with the GraphQL loan type classification.
   Each delta from fact_maple_otl_principal_by_loan is tagged with
   external vs liquidity management, then accumulated per loan. #}

WITH per_loan_deltas AS (
    SELECT
        p.date,
        p.loan_address,
        p.pool_name,
        COALESCE(lt.loan_type, 'external') AS loan_type,
        p.delta
    FROM {{ ref('fact_maple_otl_principal_by_loan') }} p
    LEFT JOIN {{ ref('fact_maple_loan_type_classification') }} lt
        ON LOWER(p.loan_address) = LOWER(lt.loan_id)
    WHERE p.loan_address IS NOT NULL
),

{# Running outstanding per loan = cumulative sum of deltas #}
loan_running AS (
    SELECT
        date,
        loan_address,
        pool_name,
        loan_type,
        delta,
        SUM(delta) OVER (
            PARTITION BY loan_address
            ORDER BY date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS loan_outstanding
    FROM per_loan_deltas
),

{# Forward-fill to daily using date spine #}
date_spine AS (
    SELECT date
    FROM {{ ref('dim_date_spine') }}
    WHERE date >= '2023-06-01' AND date < TO_DATE(SYSDATE())
),

loan_date_ranges AS (
    SELECT
        loan_address,
        pool_name,
        loan_type,
        MIN(date) AS first_date,
        MAX(date) AS last_event_date
    FROM loan_running
    GROUP BY 1, 2, 3
),

loan_daily AS (
    SELECT
        ds.date,
        ldr.loan_address,
        ldr.pool_name,
        ldr.loan_type,
        LAST_VALUE(lr.loan_outstanding) IGNORE NULLS OVER (
            PARTITION BY ldr.loan_address
            ORDER BY ds.date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS outstanding
    FROM date_spine ds
    CROSS JOIN loan_date_ranges ldr
    LEFT JOIN loan_running lr
        ON ldr.loan_address = lr.loan_address AND ds.date = lr.date
    WHERE ds.date >= ldr.first_date
)

SELECT
    date,
    pool_name,
    loan_type,
    SUM(GREATEST(COALESCE(outstanding, 0), 0)) AS outstanding
FROM loan_daily
GROUP BY 1, 2, 3
HAVING SUM(GREATEST(COALESCE(outstanding, 0), 0)) > 0
ORDER BY 1 DESC, 2, 3
