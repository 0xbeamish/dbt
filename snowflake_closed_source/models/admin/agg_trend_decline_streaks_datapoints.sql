{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS",
        tags=["insights_flags"]
    )
}}

{#
    For each decline streak flag in AGG_TREND_DECLINE_STREAKS, join back to the
    source metric tables to produce one row per daily data point. Full history —
    no date window applied.

    Grain: (domain, entity_id, metric, flag, datapoint_date)
#}

WITH

decline_flags AS (
    SELECT
        domain,
        entity_id,
        METRIC_NAME,
        metric_type,
        unit,
        flag,
        duration,
        start_value,
        end_value,
        period_start_date,
        period_end_date,
        cmp_date,
        date_range,
        fiscal_year_end,
        fiscal_period_end,
        latest_report_date
    FROM {{ ref('agg_trend_decline_streaks') }}
)

SELECT
    f.domain,
    f.entity_id,
    f.METRIC_NAME,
    f.metric_type,
    f.unit,
    f.flag,
    f.duration,
    f.start_value,
    f.end_value,
    f.period_start_date,
    f.period_end_date,
    f.cmp_date,
    f.date_range,
    f.fiscal_year_end,
    f.fiscal_period_end,
    f.latest_report_date,
    d.DATE AS datapoint_date,
    d.METRIC_VALUE AS datapoint_value
FROM decline_flags f
INNER JOIN {{ ref('stg_daily_source_data') }} d
    ON f.domain = d.domain
    AND f.entity_id = d.entity_id
    AND f.METRIC_NAME = d.METRIC_NAME
WHERE f.domain != 'equity'

{% if var('include_equities', false) %}
UNION ALL

SELECT
    f.domain,
    f.entity_id,
    f.METRIC_NAME,
    f.metric_type,
    f.unit,
    f.flag,
    f.duration,
    f.start_value,
    f.end_value,
    f.period_start_date,
    f.period_end_date,
    f.cmp_date,
    f.date_range,
    f.fiscal_year_end,
    f.fiscal_period_end,
    f.latest_report_date,
    e.period_start AS datapoint_date,
    e.period_value AS datapoint_value
FROM decline_flags f
INNER JOIN {{ ref('stg_equities_classified_source_data') }} e
    ON f.domain = e.domain
    AND f.entity_id = e.entity_id
    AND f.METRIC_NAME = e.METRIC_NAME
WHERE f.domain = 'equity'
  AND e.period_start <= f.period_end_date
{% endif %}
