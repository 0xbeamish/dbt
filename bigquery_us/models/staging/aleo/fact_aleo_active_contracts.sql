{{ config(
    materialized = "table"
) }}

WITH
    -- Step 1: All deployed contracts
    deployed_contracts AS (
        SELECT DISTINCT program_id
        FROM {{ ref('fact_aleo_deployed_contracts') }}
    ),

    -- Step 2: All transitions involving those contracts
    contract_calls AS (
        SELECT
            DATE(t.block_timestamp) AS call_date,
            t.program AS program_id
        FROM {{ source("ALEO_BIGQUERY", "TRANSITION") }} t
        INNER JOIN deployed_contracts dc
            ON LOWER(t.program) = LOWER(dc.program_id)
        WHERE t.block_timestamp IS NOT NULL
    ),

    -- Step 3: Generate all possible dates from min to max block date
    all_dates AS (
        SELECT
            GENERATE_DATE_ARRAY(
                (SELECT MIN(call_date) FROM contract_calls),
                (SELECT MAX(call_date) FROM contract_calls)
            ) AS date_array
    ),
    date_series AS (
        SELECT date AS date
        FROM all_dates, UNNEST(date_array) AS date
    )

-- Step 4: For each date, count unique contracts active in the past 30 days
SELECT
    ds.date,
    COUNT(DISTINCT cc.program_id) AS active_contracts
FROM date_series ds
LEFT JOIN contract_calls cc
    ON cc.call_date BETWEEN DATE_SUB(ds.date, INTERVAL 30 DAY) AND ds.date
GROUP BY 1
ORDER BY 1 DESC