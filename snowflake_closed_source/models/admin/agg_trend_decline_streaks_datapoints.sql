{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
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
        metric_name,
        metric_type,
        unit,
        flag,
        duration,
        start_value,
        end_value,
        period_start_date,
        period_end_date,
        date_range
    FROM {{ ref('agg_trend_decline_streaks') }}
)

SELECT
    f.domain,
    f.entity_id,
    f.metric_name,
    f.metric_type,
    f.unit,
    f.flag,
    f.duration,
    f.start_value,
    f.end_value,
    f.period_start_date,
    f.period_end_date,
    f.date_range,
    d.DATE AS datapoint_date,
    d.METRIC_VALUE AS datapoint_value
FROM decline_flags f
INNER JOIN {{ ref('stg_daily_source_data') }} d
    ON f.domain = d.domain
    AND f.entity_id = d.entity_id
    AND f.metric_name = d.metric_name
