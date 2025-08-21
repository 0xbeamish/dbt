{{config(
    materialized = 'table',
    snowflake_warehouse = 'HEAVEN'
)}}



WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date,
    FROM {{ source('PROD_LANDING', 'raw_heaven_fees_and_volume') }}
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:day::string, ' ', 1)) AS date,
        f.value:fee_percentage::FLOAT     AS fee_percentage,
        f.value:fee_transfer_count::NUMBER AS fee_transfer_count,
        f.value:sol_fees::FLOAT           AS sol_fees,
        f.value:total_volume_usd::FLOAT   AS total_volume_usd,
        f.value:usd_fees::FLOAT           AS usd_fees
    FROM {{ source('PROD_LANDING', 'raw_heaven_fees_and_volume') }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    f.date,
    f.fee_percentage,
    f.fee_transfer_count,
    f.sol_fees,
    f.total_volume_usd,
    f.usd_fees
FROM flattened_json f
