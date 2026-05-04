{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

{#
    For each ATH flag in AGG_ALL_TIME_HIGH (protocols + stablecoins only),
    join back to the source metric tables to produce one row per daily data point.
    Full history — no date window applied.

    Grain: (domain, entity_id, metric_name, horizon, date)
#}

WITH

ath_flags AS (
    SELECT
        domain,
        entity_id,
        METRIC_NAME,
        metric_type,
        unit,
        horizon,
        new_value,
        new_date,
        previous_ath_value,
        previous_ath_date,
        percent_above_previous,
        period_end_date,
        fiscal_year,
        fiscal_period,
        report_date
    FROM {{ ref('agg_all_time_high') }}
)

SELECT
    f.domain,
    f.entity_id,
    f.METRIC_NAME,
    f.metric_type,
    f.unit,
    f.horizon,
    f.new_value,
    f.new_date,
    f.previous_ath_value,
    f.previous_ath_date,
    f.percent_above_previous,
    f.period_end_date,
    f.fiscal_year,
    f.fiscal_period,
    f.report_date,
    d.DATE AS datapoint_date,
    d.METRIC_VALUE AS datapoint_value
FROM ath_flags f
INNER JOIN {{ ref('stg_daily_source_data') }} d
    ON f.domain = d.domain
    AND f.entity_id = d.entity_id
    AND f.METRIC_NAME = d.metric_name
WHERE f.domain != 'equity'

{% if var('include_equities', false) %}
UNION ALL

SELECT
    f.domain,
    f.entity_id,
    f.METRIC_NAME,
    f.metric_type,
    f.unit,
    f.horizon,
    f.new_value,
    f.new_date,
    f.previous_ath_value,
    f.previous_ath_date,
    f.percent_above_previous,
    f.period_end_date,
    f.fiscal_year,
    f.fiscal_period,
    f.report_date,
    e.period_start AS datapoint_date,
    e.period_value AS datapoint_value
FROM ath_flags f
INNER JOIN {{ ref('stg_equities_classified_source_data') }} e
    ON f.domain = e.domain
    AND f.entity_id = e.entity_id
    AND f.METRIC_NAME = e.metric_name
WHERE f.domain = 'equity'
  AND f.horizon = 'quarterly'
  AND e.period_start <= f.new_date
{% endif %}
