{{
    config(
        materialized="table",
        snowflake_warehouse="CONFLUX",
    )
}}

WITH ranked AS (
    SELECT 
        *,
        ROW_NUMBER() OVER (
            PARTITION BY CAST(EXTRACTION_DATE AS DATE)
            ORDER BY EXTRACTION_DATE DESC
        ) AS rn
    FROM {{ source("PROD_LANDING", "raw_conflux_supply") }}
),
supply_data AS (
    SELECT
        EXTRACTION_DATE::date as date,
        SOURCE_JSON:"totalIssued"::NUMBER / 1e18 AS totalIssued,
        SOURCE_JSON:"totalCirculating"::NUMBER / 1e18 AS totalCirculating,
        SOURCE_JSON:"totalStaking"::NUMBER / 1e18 AS totalStaking,
        SOURCE_JSON:"totalCollateral"::NUMBER / 1e18 AS totalCollateral,
        SOURCE_JSON:"nullAddressBalance"::NUMBER / 1e18 AS nullAddressBalance,
        SOURCE_JSON:"twoYearUnlockBalance"::NUMBER / 1e18 AS twoYearUnlockBalance,
        SOURCE_JSON:"fourYearUnlockBalance"::NUMBER / 1e18 AS fourYearUnlockBalance
    FROM ranked
    WHERE rn = 1
),
date_spine AS (
    SELECT
        ds.date
    FROM {{ ref('dim_date_spine') }} ds
    WHERE ds.date >= (SELECT MIN(date) FROM supply_data)
        AND ds.date <= TO_DATE(SYSDATE())
),
data_with_date_spine AS (
    SELECT
        ds.date,
        sd.totalIssued,
        sd.totalCirculating,
        sd.totalStaking,
        sd.totalCollateral,
        sd.nullAddressBalance,
        sd.twoYearUnlockBalance,
        sd.fourYearUnlockBalance
    FROM date_spine ds
    LEFT JOIN supply_data sd ON ds.date = sd.date
),
forward_filled_data AS (
    SELECT
        date,
        COALESCE(totalIssued, LAG(totalIssued) IGNORE NULLS OVER (ORDER BY date)) AS totalIssued,
        COALESCE(totalCirculating, LAG(totalCirculating) IGNORE NULLS OVER (ORDER BY date)) AS totalCirculating,
        COALESCE(totalStaking, LAG(totalStaking) IGNORE NULLS OVER (ORDER BY date)) AS totalStaking,
        COALESCE(totalCollateral, LAG(totalCollateral) IGNORE NULLS OVER (ORDER BY date)) AS totalCollateral,
        COALESCE(nullAddressBalance, LAG(nullAddressBalance) IGNORE NULLS OVER (ORDER BY date)) AS nullAddressBalance,
        COALESCE(twoYearUnlockBalance, LAG(twoYearUnlockBalance) IGNORE NULLS OVER (ORDER BY date)) AS twoYearUnlockBalance,
        COALESCE(fourYearUnlockBalance, LAG(fourYearUnlockBalance) IGNORE NULLS OVER (ORDER BY date)) AS fourYearUnlockBalance
    FROM data_with_date_spine
)
SELECT
    date,
    totalIssued,
    totalCirculating,
    totalStaking,
    totalCollateral,
    nullAddressBalance,
    twoYearUnlockBalance,
    fourYearUnlockBalance
FROM forward_filled_data
ORDER BY date



