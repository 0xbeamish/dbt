{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

WITH
excluded_metrics AS (
    SELECT column1 AS METRIC_NAME FROM VALUES
        ('CIRCULATING_SUPPLY_NATIVE'),
        ('OUTSTANDING_SUPPLY_NATIVE'),
        ('TWITTER_FOLLOWERS'),
        ('TOTAL_SUPPLY_NATIVE'),
        ('TOTAL_ISSUANCE_NATIVE'),
        ('BLOCK_COUNT'),
        ('STABLECOIN_MC')
),

crypto_data AS (
    SELECT domain, entity_id, METRIC_NAME, DATE, METRIC_VALUE, metric_type, unit
    FROM {{ ref('stg_classified_source_data') }}
    WHERE domain = 'stablecoin_per_chain'
       OR (domain = 'protocol'
           AND METRIC_NAME NOT IN (SELECT METRIC_NAME FROM excluded_metrics)
           AND METRIC_NAME NOT LIKE '%BLOCK_TIME%'
           AND METRIC_NAME NOT LIKE 'CUMULATIVE%')
),

equities_data AS (
    SELECT
        'equity' AS domain,
        TICKER AS entity_id,
        ARTEMIS_METRIC AS METRIC_NAME,
        REPORT_DATE AS DATE,
        VALUE AS METRIC_VALUE,
        'snapshot' AS metric_type,
        'CURRENCY' AS unit
    FROM {{ source('GOLD_EQUITIES', 'FACT_EQUITIES_INTERNAL_FINANCIAL_METRICS') }}
    WHERE FISCAL_PERIOD IN ('Q1','Q2','Q3','Q4')
      AND VALUE IS NOT NULL
),

all_source_data AS (
    SELECT * FROM crypto_data
    UNION ALL
    SELECT * FROM equities_data
),

{{ detect_extreme(
    source_cte='all_source_data',
    group_cols=['domain', 'entity_id', 'METRIC_NAME'],
    value_col='METRIC_VALUE',
    date_col='DATE',
    metric_type_col='metric_type',
    horizons=['daily', 'weekly', 'monthly', 'quarterly', 'yearly'],
    direction='high'
) }},

equities_enriched AS (
    SELECT
        r.*,
        f.PERIOD_END_DATE AS period_date,
        f.REPORT_DATE AS detected_date,
        f.FISCAL_YEAR,
        f.FISCAL_PERIOD
    FROM ath_results r
    LEFT JOIN {{ source('GOLD_EQUITIES', 'FACT_EQUITIES_INTERNAL_FINANCIAL_METRICS') }} f
      ON r.entity_id = f.TICKER
      AND r.METRIC_NAME = f.ARTEMIS_METRIC
      AND r.new_date = f.REPORT_DATE
      AND f.FISCAL_PERIOD IN ('Q1','Q2','Q3','Q4')
    WHERE r.domain = 'equity'
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY r.domain, r.entity_id, r.METRIC_NAME, r.horizon, r.new_date
        ORDER BY f.PERIOD_END_DATE DESC
    ) = 1
)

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
    is_complete,
    missing_only_last_day,
    NULL AS period_date,
    NULL AS detected_date,
    NULL::INT AS fiscal_year,
    NULL::VARCHAR AS fiscal_period
FROM ath_results
WHERE domain != 'equity'

UNION ALL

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
    is_complete,
    missing_only_last_day,
    period_date,
    detected_date,
    fiscal_year,
    fiscal_period
FROM equities_enriched
