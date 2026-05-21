{{ 
    config(
        materialized='table',
        database='RESULTS',
        schema='EZ_METRICS_RAW',
        snowflake_warehouse='AERODROME',
    )
}}

WITH lps AS (
    SELECT *
    FROM {{ ref('fact_aerodrome_lps') }}
)

, deposits AS (
    SELECT 
        d.block_timestamp
        , d.from_address AS address
        , d.value
    FROM {{ ref('fact_aerodrome_locked_aero_deposits') }} d
    WHERE EXISTS (
        SELECT 1
        FROM lps
        WHERE d.from_address = lps.liquidity_provider
        AND d.block_timestamp > lps.min_date
    )
)

, withdrawals AS (
    SELECT 
        w.block_timestamp
        , w.to_address AS address 
        , w.value
    FROM {{ ref('fact_aerodrome_locked_aero_withdrawals') }} w 
    WHERE EXISTS (
        SELECT 1
        FROM lps 
        WHERE w.to_address = lps.liquidity_provider
        AND w.block_timestamp > lps.min_date
    )
)

, unioned AS (
    SELECT
        DATE_TRUNC(DAY, block_timestamp) AS date 
        , value AS aero_locked
    FROM deposits
    UNION ALL
    SELECT
        DATE_TRUNC(DAY, block_timestamp) AS date
        , -value AS aero_locked
    FROM withdrawals
)

SELECT 
    date
    , SUM(aero_locked) AS aero_locked_by_lps
    , SUM(aero_locked_by_lps) OVER (ORDER BY date ASC) AS total_running_aero_locked_by_lps
FROM unioned
GROUP BY 1