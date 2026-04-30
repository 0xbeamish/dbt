
{{ config(materialized="table", snowflake_warehouse='POLYMARKET') }}
WITH base AS(
    SELECT 
        parquet_raw:amount::FLOAT as amount, 
        REGEXP_SUBSTR(parquet_raw:block_range::VARCHAR , '\\d+') AS block_number,
        parquet_raw:id::STRING AS condition_id,
        parquet_raw:vid::BIGINT as vid
    FROM {{ source("POLYMARKET_STREAM", "FACT_POLYMARKET_OPEN_INTEREST") }}
), market_metadata AS (
    SELECT 
        DISTINCT condition_id,
        question,
        description,
        market_slug,
        tags
    FROM {{ ref("fact_polymarket_market_metadata") }}
)
SELECT
    a.*,
    b.question,
    b.description,
    b.market_slug,
    b.tags
FROM base a
LEFT JOIN {{ ref("fact_polymarket_market_metadata") }} b
ON a.condition_id = b.condition_id