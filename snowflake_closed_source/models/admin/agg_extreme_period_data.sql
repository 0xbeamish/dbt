{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

{#
    Bucketed time series for ATH/ATL sparklines at non-daily horizons.

    Mirrors agg_trend_period_data's aggregation logic (snapshot=AVG, flow=SUM)
    but emits FULL HISTORY per (domain, entity_id, metric_name, horizon) — no
    lookback. The ATH/ATL datapoint models join here for non-daily sparkline
    points; the FE caps display via MAX_NON_DAILY_BARS so wire payload size
    is bounded by the natural extent of each asset's history.

    Why a separate model: agg_trend_period_data lookbacks are sized for streak
    detection (~5x min streak length). ATH/ATL sparklines need much longer
    history to support an "all-time" narrative.
#}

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
        CASE
            WHEN b.metric_type = 'snapshot' THEN AVG(b.METRIC_VALUE)
            ELSE SUM(b.METRIC_VALUE)
        END AS period_value
    FROM base_data b
    CROSS JOIN (
        SELECT column1 AS horizon
        FROM VALUES ('weekly'), ('monthly'), ('quarterly')
    ) h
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

SELECT
    domain,
    entity_id,
    METRIC_NAME,
    metric_type,
    unit,
    period_start,
    period_value,
    horizon
FROM period_data_raw
WHERE
    CASE horizon
        WHEN 'weekly'    THEN DATEADD('day', 6, period_start)::DATE
        WHEN 'monthly'   THEN LAST_DAY(period_start)
        WHEN 'quarterly' THEN DATEADD('month', 3, period_start)::DATE - 1
    END <= (SELECT cmp_date FROM params)
