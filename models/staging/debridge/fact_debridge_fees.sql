{{ config(snowflake_warehouse="DEBRIDGE", materialized="table") }}


WITH src AS (
    SELECT
        EXTRACTION_DATE,
        PARSE_JSON(SOURCE_JSON) AS j
    FROM {{ source("PROD_LANDING", "raw_debridge_fees") }}
),
points AS (
    SELECT
        TO_DATE(e.value:date::string) AS fee_date,
        e.value:"IaaS Fees"::float     AS iaas_fees,
        e.value:"Messaging Fees"::float AS messaging_fees,
        e.value:"Meteora Trading Fees"::float AS meteora_trading_fees,
        e.value:"Trading Fees"::float  AS trading_fees,
        EXTRACTION_DATE
    FROM src,
         LATERAL FLATTEN(input => j) e
),
latest_per_day AS (
    SELECT
        fee_date,
        iaas_fees,
        messaging_fees,
        meteora_trading_fees,
        trading_fees,
        iaas_fees + messaging_fees + meteora_trading_fees + trading_fees AS total_fees,
        EXTRACTION_DATE,
        ROW_NUMBER() OVER (PARTITION BY fee_date ORDER BY EXTRACTION_DATE DESC) AS rn
    FROM points
)
SELECT
    fee_date as date,
    iaas_fees,
    messaging_fees,
    meteora_trading_fees,
    trading_fees,
    total_fees,
    SUM(total_fees) OVER (
        ORDER BY date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS cumulative_fees
FROM latest_per_day
WHERE rn = 1
ORDER BY date