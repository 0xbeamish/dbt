{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

WITH
params AS (
    SELECT
        SYSDATE()::DATE - 1 as cmp_date,
        SYSDATE()::DATE - 1
            = DATEADD('month', 3, DATE_TRUNC('quarter', SYSDATE()::DATE - 1))::DATE - 1
            as is_end_of_quarter
),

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

{{ detect_streak(
    'weekly_data', gcols, 'wd', 'decline_weekly', 4,
    "DATEADD('day', 6, MAX(period_start))::DATE::VARCHAR",
    "MAX(period_start) = (SELECT MAX(period_start) FROM weekly_data)",
    direction='down'
) }}

{{ detect_streak(
    'monthly_data', gcols, 'md', 'decline_monthly', 4,
    "LAST_DAY(MAX(period_start))::VARCHAR",
    "MAX(period_start) = (SELECT MAX(period_start) FROM monthly_data)",
    direction='down'
) }}

{{ detect_streak(
    'quarterly_data', gcols, 'qd', 'decline_quarterly', 3,
    "(DATEADD('month', 3, MAX(period_start))::DATE - 1)::VARCHAR",
    "(SELECT is_end_of_quarter FROM params) AND MAX(period_start) = DATE_TRUNC('quarter', (SELECT cmp_date FROM params))",
    direction='down'
) }}

{% if var('include_equities', false) %}

{{ equities_data_cte() }}

{{ detect_equity_streak(
    'equities_data', equity_group_cols(), 'eq_decline_streak', 'decline_quarterly', equity_min_quarters(), direction='down'
) }}

{% endif %}

all_flags AS (
    SELECT * FROM wd_results
    UNION ALL
    SELECT * FROM md_results
    UNION ALL
    SELECT * FROM qd_results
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
FROM eq_decline_streak_results
{% endif %}
