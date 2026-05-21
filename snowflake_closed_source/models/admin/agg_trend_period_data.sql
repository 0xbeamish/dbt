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
params AS (
    SELECT SYSDATE()::DATE - 1 AS cmp_date
),

base_data AS (
    SELECT domain, entity_id, METRIC_NAME, DATE, METRIC_VALUE, metric_type, unit
    FROM {{ ref('stg_classified_source_data') }}
    WHERE DATE <= (SELECT cmp_date FROM params)
      AND (
          domain = 'stablecoin_per_chain'
          OR (domain = 'protocol'
              AND UPPER(METRIC_NAME) NOT IN (SELECT column1 FROM {{ crypto_excluded_metrics() }})
              AND METRIC_NAME NOT LIKE 'CUMULATIVE%'
              AND METRIC_NAME NOT LIKE '%BLOCK_TIME%')
      )
),

{# Lookback windows sized to ~5x minimum streak length per horizon:
     weekly:    -20 weeks  -> max detectable streak of ~19 (min required: 4)
     monthly:   -18 months -> max detectable streak of ~17 (min required: 4)
     quarterly: -3 years   -> max detectable streak of ~11 (min required: 3) #}
horizons AS (
    SELECT
        column1 AS horizon,
        CASE column1
            WHEN 'weekly'    THEN DATEADD('week', -20, cmp_date)
            WHEN 'monthly'   THEN DATEADD('month', -18, cmp_date)
            WHEN 'quarterly' THEN DATEADD('year', -3, cmp_date)
        END AS lookback
    FROM VALUES ('weekly'), ('monthly'), ('quarterly')
    CROSS JOIN params
),

period_data_raw AS (
    SELECT
        b.domain,
        b.entity_id,
        b.METRIC_NAME,
        b.metric_type,
        b.unit,
        h.horizon,
        CASE h.horizon
            WHEN 'weekly'    THEN DATE_TRUNC('week', b.DATE)
            WHEN 'monthly'   THEN DATE_TRUNC('month', b.DATE)
            WHEN 'quarterly' THEN DATE_TRUNC('quarter', b.DATE)
        END AS period_start,
        {{ insights_period_value('b.metric_type', 'b.METRIC_VALUE', 'b.DATE') }} AS period_value
    FROM base_data b
    CROSS JOIN horizons h
    WHERE b.DATE >= h.lookback
    GROUP BY
        b.domain,
        b.entity_id,
        b.METRIC_NAME,
        b.metric_type,
        b.unit,
        h.horizon,
        CASE h.horizon
            WHEN 'weekly'    THEN DATE_TRUNC('week', b.DATE)
            WHEN 'monthly'   THEN DATE_TRUNC('month', b.DATE)
            WHEN 'quarterly' THEN DATE_TRUNC('quarter', b.DATE)
        END
)

,

with_cmp_date AS (
    SELECT
        domain,
        entity_id,
        METRIC_NAME,
        metric_type,
        unit,
        horizon,
        period_start,
        period_value,
        {{ horizon_period_end('horizon', 'period_start') }} AS cmp_date
    FROM period_data_raw
)

SELECT
    domain,
    entity_id,
    METRIC_NAME,
    metric_type,
    unit,
    period_start,
    period_value,
    horizon,
    cmp_date
FROM with_cmp_date
WHERE cmp_date <= (SELECT cmp_date FROM params)

{# Equity rows are intentionally NOT included here. The equity flag pipeline
   (agg_trend_streaks, _decline_streaks, _accel) reads equities directly
   from stg_equities_classified_source_data via equities_data_cte(); equity
   datapoints models join the same source view. This keeps agg_trend_period_data
   crypto-only and prevents the double-processing bug where equity rows would
   flow through both the crypto detect_streak/_accel calendar gate and the
   equity-specific detect_equity_streak/_accel per-ticker gate, producing
   duplicate flags on calendar-quarter boundaries. #}
