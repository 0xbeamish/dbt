{{config(
    materialized = 'table',
    snowflake_warehouse = 'HEAVEN'
)}}



WITH max_date AS (
    SELECT
        max(extraction_date) as extraction_date
    FROM {{ source('PROD_LANDING', 'raw_heaven_coins_minted') }}
),
flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(SPLIT_PART(f.value:date::string, ' ', 1)) AS date,
        f.value:platform::STRING AS platform,
        f.value:tokens_created::NUMBER AS tokens_created
    FROM {{ source('PROD_LANDING', 'raw_heaven_coins_minted') }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) f
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)
SELECT
    t1.date,
    t1.platform,
    t1.tokens_created
FROM flattened_json t1
