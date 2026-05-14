{{ config(severity='error', snowflake_warehouse='PRODUCT_ANALYTICS') }}

WITH polymarket_oi AS (
    SELECT DISTINCT
        metric_type,
        source_aggregation_type,
        source_dimension_type,
        source_cache_dimension
    FROM {{ ref('stg_classified_source_data') }}
    WHERE domain = 'protocol'
      AND LOWER(entity_id) = 'polymarket'
      AND UPPER(METRIC_NAME) = 'OPEN_INTEREST'
)

SELECT
    'missing_polymarket_open_interest' AS failure_reason,
    NULL AS metric_type,
    NULL AS source_aggregation_type,
    NULL AS source_dimension_type,
    NULL AS source_cache_dimension
WHERE NOT EXISTS (SELECT 1 FROM polymarket_oi)

UNION ALL

SELECT
    'polymarket_open_interest_not_last_snapshot' AS failure_reason,
    metric_type,
    source_aggregation_type,
    source_dimension_type,
    source_cache_dimension
FROM polymarket_oi
WHERE metric_type != 'snapshot'
   OR source_aggregation_type != 'LAST'
   OR UPPER(source_dimension_type) != 'TOTAL'
   OR UPPER(source_cache_dimension) != 'TOTAL'
