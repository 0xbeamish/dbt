{{
    config(
        materialized='incremental',
        snowflake_warehouse='AERODROME',
        incremental_strategy='merge',
        unique_key=['date', 'pool'],
        database='aerodrome',
        schema='raw',
        alias='fact_aerodrome_pool_fees'
    )
}}

WITH flattened AS (
    SELECT 
        f.value:"call_block_date"::DATE AS date 
        , f.value:"pool"::VARCHAR AS pool
        , f.value:"pool_type"::VARCHAR AS pool_type
        , f.value:"fee"::FLOAT AS fee_raw
        , apf.extraction_date
    FROM {{ source('PROD_LANDING', 'aerodrome_pool_fees') }} apf,
    LATERAL FLATTEN (input => source_json) f
    WHERE 1=1
    {% if is_incremental() %}
        AND apf.extraction_date > (select max(extraction_date) from {{ this }})
    {% endif %}
    QUALIFY ROW_NUMBER() OVER (PARTITION BY f.value:"call_block_date"::DATE, f.value:"pool"::VARCHAR ORDER BY apf.extraction_date DESC) = 1
)

-- more info on fees from the Aerodrome team here: https://dune.com/queries/4922371/8147266
SELECT
    date 
    , pool 
    , CASE 
        WHEN pool_type = 'cl' THEN fee_raw / 1000000
        WHEN pool_type = 'non_cl' THEN fee_raw / 10000
    END AS fee
    , extraction_date
FROM flattened