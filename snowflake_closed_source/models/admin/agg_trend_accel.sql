{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

WITH
all_period_data AS (
    SELECT domain, entity_id, METRIC_NAME, metric_type, unit, period_start, period_value, horizon
    FROM {{ ref('agg_trend_period_data') }}
),

weekly_data AS (
    SELECT domain, entity_id, METRIC_NAME, metric_type, unit, period_start, period_value
    FROM all_period_data
    WHERE horizon = 'weekly'
),

monthly_data AS (
    SELECT domain, entity_id, METRIC_NAME, metric_type, unit, period_start, period_value
    FROM all_period_data
    WHERE horizon = 'monthly'
),

quarterly_data AS (
    SELECT domain, entity_id, METRIC_NAME, metric_type, unit, period_start, period_value
    FROM all_period_data
    WHERE horizon = 'quarterly'
),

{% set gcols = ['domain', 'entity_id', 'METRIC_NAME'] %}

{{ detect_accel(
    'weekly_data', gcols, 'wa', 'accel_weekly', 4,
    "DATEADD('day', 6, MAX(period_start))::DATE::VARCHAR",
    'weeks',
    "MAX(period_start) = (SELECT MAX(period_start) FROM weekly_data)"
) }}

{{ detect_accel(
    'monthly_data', gcols, 'ma', 'accel_monthly', 4,
    "LAST_DAY(MAX(period_start))::VARCHAR",
    'months',
    "MAX(period_start) = (SELECT MAX(period_start) FROM monthly_data)"
) }}

{{ detect_accel(
    'quarterly_data', gcols, 'qa', 'accel_quarterly', 3,
    "(DATEADD('month', 3, MAX(period_start))::DATE - 1)::VARCHAR",
    'quarters',
    "MAX(period_start) = (SELECT MAX(period_start) FROM quarterly_data)"
) }}

{% if var('include_equities', false) %}

{{ equities_data_cte() }}

{{ detect_equity_accel(
    'equities_data', equity_group_cols(), 'eq_accel', 'accel_quarterly', equity_min_quarters()
) }}

{% endif %}

all_flags AS (
    SELECT * FROM wa_results
    UNION ALL
    SELECT * FROM ma_results
    UNION ALL
    SELECT * FROM qa_results
)

SELECT
    domain,
    entity_id,
    METRIC_NAME,
    metric_type,
    unit,
    flag,
    CASE
        WHEN flag LIKE '%weekly'    THEN streak_length || ' weeks'
        WHEN flag LIKE '%monthly'   THEN streak_length || ' months'
        WHEN flag LIKE '%quarterly' THEN streak_length || ' quarters'
    END AS duration,
    ROUND(start_value, 2) AS start_value,
    ROUND(end_value, 2)   AS end_value,
    period_start_date,
    period_end_date,
    date_range,
    NULL::INT     AS fiscal_year_end,
    NULL::VARCHAR AS fiscal_period_end,
    NULL::DATE    AS latest_report_date
FROM all_flags

{% if var('include_equities', false) %}
UNION ALL

SELECT
    domain,
    entity_id,
    metric_name AS METRIC_NAME,
    metric_type,
    unit,
    flag,
    streak_length || ' quarters' AS duration,
    ROUND(start_value, 2)        AS start_value,
    ROUND(end_value, 2)          AS end_value,
    period_start_date,
    period_end_date,
    date_range,
    fiscal_year_end,
    fiscal_period_end,
    latest_report_date
FROM eq_accel_results
{% endif %}
