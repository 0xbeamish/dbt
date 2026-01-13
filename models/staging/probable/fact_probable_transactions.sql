{{ config(
    materialized="table",
    snowflake_warehouse="PROBABLE"
) }}

WITH source_data AS (
    SELECT
        source_json,
        extraction_date,
        source_url
    FROM {{ source('PROD_LANDING', 'raw_probable_transactions') }}
),

flattened AS (
    SELECT
        TO_DATE(REPLACE(f.value:"Date"::string, ' UTC', '')) as date,
        f.value:"Transactions"::int as transactions,
        extraction_date
    FROM source_data,
    LATERAL FLATTEN(input => source_json) f
)

SELECT
    date,
    transactions
FROM flattened
QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY extraction_date DESC) = 1
