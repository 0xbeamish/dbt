{{ config(severity='error', snowflake_warehouse='PRODUCT_ANALYTICS') }}

WITH polymarket_periods AS (
    SELECT
        domain,
        entity_id,
        METRIC_NAME,
        metric_type,
        horizon,
        period_start,
        period_value
    FROM {{ ref('agg_trend_period_data') }}
    WHERE domain = 'protocol'
      AND LOWER(entity_id) = 'polymarket'
      AND UPPER(METRIC_NAME) = 'OPEN_INTEREST'
),

period_source_values AS (
    SELECT
        p.domain,
        p.entity_id,
        p.METRIC_NAME,
        p.metric_type,
        p.horizon,
        p.period_start,
        p.period_value,
        COUNT(*) AS source_point_count,
        SUM(d.METRIC_VALUE) AS source_sum_value,
        MAX_BY(d.METRIC_VALUE, d.DATE) AS expected_last_value
    FROM polymarket_periods p
    INNER JOIN {{ ref('stg_classified_source_data') }} d
        ON p.domain = d.domain
        AND p.entity_id = d.entity_id
        AND p.METRIC_NAME = d.METRIC_NAME
        AND d.DATE >= p.period_start
        AND d.DATE <= CASE p.horizon
            WHEN 'weekly'    THEN DATEADD('day', 6, p.period_start)::DATE
            WHEN 'monthly'   THEN LAST_DAY(p.period_start)
            WHEN 'quarterly' THEN DATEADD('month', 3, p.period_start)::DATE - 1
        END
    GROUP BY
        p.domain,
        p.entity_id,
        p.METRIC_NAME,
        p.metric_type,
        p.horizon,
        p.period_start,
        p.period_value
)

SELECT
    'polymarket_open_interest_period_missing' AS failure_reason,
    NULL AS domain,
    NULL AS entity_id,
    NULL AS METRIC_NAME,
    NULL AS metric_type,
    NULL AS horizon,
    NULL AS period_start,
    NULL AS period_value,
    NULL AS expected_last_value,
    NULL AS source_sum_value,
    NULL AS source_point_count
WHERE NOT EXISTS (SELECT 1 FROM polymarket_periods)

UNION ALL

SELECT
    'polymarket_open_interest_period_not_last' AS failure_reason,
    domain,
    entity_id,
    METRIC_NAME,
    metric_type,
    horizon,
    period_start,
    period_value,
    expected_last_value,
    source_sum_value,
    source_point_count
FROM period_source_values
WHERE source_point_count > 1
  AND ABS(source_sum_value - expected_last_value) > 0.01
  AND ABS(period_value - expected_last_value) > GREATEST(ABS(expected_last_value) * 0.000001, 0.01)
