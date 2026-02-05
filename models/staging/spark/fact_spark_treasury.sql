{{ config(materialized="table") }}

-- Parse Spark Protocol treasury data from Block Analitica API
-- Source: https://spark2-api.blockanalitica.com/sparkstar/sparklend/treasury/

WITH raw_data AS (
    SELECT
        SOURCE_JSON,
        EXTRACTION_DATE
    FROM {{ source("PROD_LANDING", "RAW_SPARK_TREASURY") }}
    WHERE EXTRACTION_DATE = (SELECT MAX(EXTRACTION_DATE)
                             FROM {{ source("PROD_LANDING", "RAW_SPARK_TREASURY") }})
),

-- Flatten the historic array into rows
treasury_history AS (
    SELECT
        TO_DATE(record.value:date::string) AS date,
        TRY_CAST(record.value:total_treasury::string AS FLOAT) AS treasury
    FROM raw_data,
    LATERAL FLATTEN(input => raw_data.SOURCE_JSON:historic) record
)

SELECT
    date,
    treasury,
    'spark' as protocol
FROM treasury_history
WHERE treasury IS NOT NULL
    AND date IS NOT NULL
ORDER BY date DESC
