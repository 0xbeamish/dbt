{{
    config(
        materialized='table',
        snowflake_warehouse='KAIA',
    )
}}

WITH dist_txn AS (
    SELECT 
        block_time::date AS date,
        SUM(TRY_CAST(value AS DOUBLE)) / 1e18 AS total_value
    FROM (
        SELECT DISTINCT
            tx_hash,
            block_time,
            value
        FROM {{ source("KAIA_DUNE", "traces") }}
        WHERE LOWER(tx_to_hex) IN (
            LOWER('0xdd413c62b3882c4ea8398cb23714743d88fcead8'),
            LOWER('0x587e624a5e8d8b6064643eab18734245a9defcde')
        )
    ) dedup
    GROUP BY 1
),
emissions AS (
    SELECT 
        time::date AS date,
        COUNT(*) AS blocks
    FROM {{ source("KAIA_DUNE", "blocks") }}
    WHERE time >= '2024-09-28'
    GROUP BY 1
),
date_spine AS (
    SELECT 
        date
    FROM {{ ref("dim_date_spine") }}
    WHERE date >= '2024-08-28'
)
SELECT 
    ds.date,
    SUM(COALESCE(d.total_value, 0)) 
        OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_outflow,
    SUM(COALESCE(e.blocks, 0) * 4.8) OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cu_emissions,
    489879433 + cu_emissions - cumulative_outflow as foundation_balance
FROM date_spine ds
LEFT JOIN dist_txn d ON ds.date = d.date
LEFT JOIN emissions e ON ds.date = e.date
WHERE ds.date <= CURRENT_DATE
ORDER BY ds.date