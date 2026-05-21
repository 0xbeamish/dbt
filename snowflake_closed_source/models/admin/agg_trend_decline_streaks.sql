{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS",
        tags=["insights_flags"]
    )
}}

WITH
{{ trend_params_cte() }}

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
    'weekly_data', gcols, 'wd', 'decline_weekly', min_streak_weekly(),
    "DATEADD('day', 6, MAX(period_start))::DATE::VARCHAR",
    'week',
    "MAX(period_start) = (SELECT MAX(period_start) FROM weekly_data)",
    direction='down'
) }}

{{ detect_streak(
    'monthly_data', gcols, 'md', 'decline_monthly', min_streak_monthly(),
    "LAST_DAY(MAX(period_start))::VARCHAR",
    'month',
    "MAX(period_start) = (SELECT MAX(period_start) FROM monthly_data)",
    direction='down'
) }}

{{ detect_streak(
    'quarterly_data', gcols, 'qd', 'decline_quarterly', min_streak_quarterly(),
    "(DATEADD('month', 3, MAX(period_start))::DATE - 1)::VARCHAR",
    'quarter',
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
    -- cmp_date mirrors period_end_date for streaks; ATH/ATL crypto is where the two diverge.
    period_end_date AS cmp_date,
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
    period_end_date AS cmp_date,
    date_range,
    fiscal_year_end,
    fiscal_period_end,
    latest_report_date
FROM eq_decline_streak_results
{% endif %}
