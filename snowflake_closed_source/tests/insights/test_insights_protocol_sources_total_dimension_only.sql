{{ config(severity='error', snowflake_warehouse='PRODUCT_ANALYTICS') }}

WITH non_total_protocol_rows AS (
    SELECT
        'stg_classified_source_data' AS source_model,
        domain,
        entity_id,
        METRIC_NAME AS metric_name,
        DATE,
        source_dimension_type,
        source_cache_dimension
    FROM {{ ref('stg_classified_source_data') }}
    WHERE domain = 'protocol'
      AND (
          source_dimension_type IS NULL
          OR source_cache_dimension IS NULL
          OR UPPER(source_dimension_type) != 'TOTAL'
          OR UPPER(source_cache_dimension) != 'TOTAL'
      )

    UNION ALL

    SELECT
        'stg_daily_source_data' AS source_model,
        domain,
        entity_id,
        metric_name,
        DATE,
        source_dimension_type,
        source_cache_dimension
    FROM {{ ref('stg_daily_source_data') }}
    WHERE domain = 'protocol'
      AND (
          source_dimension_type IS NULL
          OR source_cache_dimension IS NULL
          OR UPPER(source_dimension_type) != 'TOTAL'
          OR UPPER(source_cache_dimension) != 'TOTAL'
      )
),

required_protocol_sources AS (
    SELECT column1 AS source_model, column2 AS entity_id, column3 AS metric_name
    FROM VALUES
        ('stg_classified_source_data', 'polymarket', 'OPEN_INTEREST'),
        ('stg_daily_source_data', 'polymarket', 'OPEN_INTEREST')
),

available_protocol_sources AS (
    SELECT DISTINCT
        'stg_classified_source_data' AS source_model,
        LOWER(entity_id) AS entity_id,
        UPPER(METRIC_NAME) AS metric_name
    FROM {{ ref('stg_classified_source_data') }}
    WHERE domain = 'protocol'

    UNION

    SELECT DISTINCT
        'stg_daily_source_data' AS source_model,
        LOWER(entity_id) AS entity_id,
        UPPER(metric_name) AS metric_name
    FROM {{ ref('stg_daily_source_data') }}
    WHERE domain = 'protocol'
),

missing_required_protocol_sources AS (
    SELECT
        r.source_model,
        'protocol' AS domain,
        r.entity_id,
        r.metric_name,
        NULL::DATE AS DATE,
        NULL::VARCHAR AS source_dimension_type,
        NULL::VARCHAR AS source_cache_dimension
    FROM required_protocol_sources r
    LEFT JOIN available_protocol_sources a
        ON r.source_model = a.source_model
        AND r.entity_id = a.entity_id
        AND r.metric_name = a.metric_name
    WHERE a.source_model IS NULL
)

SELECT
    source_model,
    domain,
    entity_id,
    metric_name,
    DATE,
    source_dimension_type,
    source_cache_dimension
FROM non_total_protocol_rows

UNION ALL

SELECT
    source_model,
    domain,
    entity_id,
    metric_name,
    DATE,
    source_dimension_type,
    source_cache_dimension
FROM missing_required_protocol_sources
