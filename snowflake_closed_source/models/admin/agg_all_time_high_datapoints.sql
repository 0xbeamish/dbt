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
    For each ATH flag in AGG_ALL_TIME_HIGH, join back to the appropriate
    source for sparkline points at the right cadence:

      - daily horizon  → stg_daily_source_data (daily granularity)
      - weekly/monthly/quarterly → agg_extreme_period_data (bucketed by metric_type)
      - yearly         → dropped (no bucketed source for yearly today)
      - equity         → stg_equities_classified_source_data (quarterly only)

    Full history — no date window applied. data-svc applies the daily 365d
    filter; the FE caps non-daily display via MAX_NON_DAILY_BARS.

    Grain: (domain, entity_id, metric_name, horizon, datapoint_date)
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
        cmp_date,
        period_end_date,
        fiscal_year,
        fiscal_period,
        report_date
    FROM {{ ref('agg_all_time_high') }}
)

-- Crypto / stablecoin daily horizon: join daily source.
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
    f.cmp_date,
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
    AND f.METRIC_NAME = d.METRIC_NAME
WHERE f.domain != 'equity'
  AND f.horizon = 'daily'

UNION ALL

-- Crypto / stablecoin non-daily horizons: join the bucketed extreme period data.
-- Yearly is intentionally absent (agg_extreme_period_data only emits weekly/monthly/quarterly).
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
    f.cmp_date,
    f.period_end_date,
    f.fiscal_year,
    f.fiscal_period,
    f.report_date,
    pd.period_start AS datapoint_date,
    pd.period_value AS datapoint_value
FROM ath_flags f
INNER JOIN {{ ref('agg_extreme_period_data') }} pd
    ON pd.domain = f.domain
    AND pd.entity_id = f.entity_id
    AND pd.METRIC_NAME = f.METRIC_NAME
    AND pd.horizon = f.horizon
WHERE f.domain != 'equity'
  AND f.horizon IN ('weekly', 'monthly', 'quarterly')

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
    f.cmp_date,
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
    AND f.METRIC_NAME = e.METRIC_NAME
WHERE f.domain = 'equity'
  AND f.horizon = 'quarterly'
  AND e.period_start <= f.new_date
{% endif %}
