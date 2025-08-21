{{config(
    materialized = 'table',
    snowflake_warehouse = 'HEAVEN'
)}}


WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM {{ source('PROD_LANDING', 'raw_heaven_active_addresses') }}
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:day::string, ' ', 1)) AS date,
        f.value:active_wallets::NUMBER     AS active_wallets,
        f.value:number_of_trades::NUMBER   AS number_of_trades,
        f.value:total_volume_usd::FLOAT    AS total_volume_usd
    FROM {{ source('PROD_LANDING', 'raw_heaven_active_addresses') }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    f.date,
    f.active_wallets,
    f.number_of_trades,
    f.total_volume_usd
FROM flattened_json f
