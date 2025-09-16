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
)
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



