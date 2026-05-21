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
crypto_data AS (
    SELECT domain, entity_id, METRIC_NAME, DATE, METRIC_VALUE, metric_type, unit
    FROM {{ ref('stg_classified_source_data') }}
    WHERE domain = 'stablecoin_per_chain'
       OR (domain = 'protocol'
           AND METRIC_NAME NOT IN (SELECT column1 FROM {{ crypto_excluded_metrics() }})
           AND METRIC_NAME NOT LIKE '%BLOCK_TIME%'
           AND METRIC_NAME NOT LIKE 'CUMULATIVE%')
),

{{ detect_extreme(
    source_cte='crypto_data',
    group_cols=['domain', 'entity_id', 'METRIC_NAME'],
    value_col='METRIC_VALUE',
    date_col='DATE',
    metric_type_col='metric_type',
    horizons=['daily', 'weekly', 'monthly', 'quarterly'],
    direction='low'
) }},

-- Partial-day guard: precompute the prior-3-reporting-period rolling
-- average per (entity_id, metric_name) so the final SELECT can drop
-- daily-horizon ATL flags whose NEW_VALUE is a discontinuous low.
-- The ROWS frame counts rows in DATE order, not calendar days — for
-- daily-cadence metrics that's equivalent to "prior 3 days," and for
-- sparse-reporting metrics it correctly compares against the metric's
-- own cadence rather than against a calendar window of mostly missing
-- rows. See: docs/superpowers/specs/2026-05-12-insights-partial-data-guard-design.md
daily_baselines AS (
    SELECT
        entity_id,
        METRIC_NAME,
        DATE,
        AVG(METRIC_VALUE) OVER (
            PARTITION BY entity_id, METRIC_NAME
            ORDER BY DATE
            ROWS BETWEEN 3 PRECEDING AND 1 PRECEDING
        ) AS prior_3_avg,
        COUNT(*) OVER (
            PARTITION BY entity_id, METRIC_NAME
            ORDER BY DATE
            ROWS BETWEEN 3 PRECEDING AND 1 PRECEDING
        ) AS prior_3_cnt
    FROM crypto_data
),

-- Drop daily-horizon flags where NEW_VALUE is < 50% of prior 3-day avg.
-- Non-daily horizons pass through unchanged. Flags with insufficient
-- prior history (< 2 prior rows) also pass through — we can't judge
-- partial-day vs real-low without a baseline.
filtered_atl AS (
    SELECT r.*
    FROM atl_results r
    LEFT JOIN daily_baselines b
      ON  b.entity_id  = r.entity_id
     AND  b.METRIC_NAME = r.METRIC_NAME
     AND  b.DATE        = r.new_date
    -- Drop only when ALL of: daily horizon AND we have a usable baseline
    -- AND the value is below 50% of that baseline. Everything else passes.
    WHERE NOT (
        r.horizon = 'daily'
        AND b.prior_3_cnt >= 2
        AND b.prior_3_avg IS NOT NULL
        AND b.prior_3_avg > 0
        AND r.new_value < 0.50 * b.prior_3_avg
    )
)

{% if var('include_equities', false) %}
,

{{ equities_data_cte() }}

{{ detect_equity_extreme(
    source_cte='equities_data',
    group_cols=equity_group_cols(),
    prefix='eq_atl',
    value_col='period_value',
    date_col='period_start',
    direction='low'
) }}

{% endif %}

SELECT
    domain,
    entity_id,
    METRIC_NAME,
    metric_type,
    unit,
    horizon,
    new_value,
    new_date,
    previous_atl_value,
    previous_atl_date,
    percent_below_previous,
    is_complete,
    missing_only_last_day,
    {{ horizon_period_end('horizon', 'new_date') }} AS cmp_date,
    NULL::DATE    AS period_end_date,
    NULL::INT     AS fiscal_year,
    NULL::VARCHAR AS fiscal_period,
    NULL::DATE    AS report_date
FROM filtered_atl

{% if var('include_equities', false) %}
UNION ALL

SELECT
    domain,
    entity_id,
    metric_name AS METRIC_NAME,
    metric_type,
    unit,
    horizon,
    new_value,
    new_date,
    previous_atl_value,
    previous_atl_date,
    percent_below_previous,
    TRUE  AS is_complete,
    FALSE AS missing_only_last_day,
    period_end_date AS cmp_date,
    period_end_date,
    fiscal_year,
    fiscal_period,
    report_date
FROM eq_atl_results
{% endif %}
