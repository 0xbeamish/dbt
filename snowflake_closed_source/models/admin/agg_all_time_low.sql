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
    SELECT column1 AS metric_name FROM VALUES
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
           AND METRIC_NAME NOT IN (SELECT metric_name FROM excluded_metrics)
           AND METRIC_NAME NOT LIKE '%BLOCK_TIME%'
           AND METRIC_NAME NOT LIKE 'CUMULATIVE%')
),

{{ detect_extreme(
    source_cte='crypto_data',
    group_cols=['domain', 'entity_id', 'METRIC_NAME'],
    value_col='METRIC_VALUE',
    date_col='DATE',
    metric_type_col='metric_type',
    horizons=['daily', 'weekly', 'monthly', 'quarterly', 'yearly'],
    direction='low'
) }}

{% if var('include_equities', false) %}
,

{{ equities_data_cte() }}

{{ detect_equity_extreme(
    source_cte='equities_data',
    group_cols=equity_group_cols(),
    value_col='period_value',
    date_col='period_start',
    direction='low'
) }}

{% endif %}

SELECT
    domain,
    entity_id,
    metric_name,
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
    NULL::DATE    AS period_end_date,
    NULL::INT     AS fiscal_year,
    NULL::VARCHAR AS fiscal_period,
    NULL::DATE    AS report_date
FROM atl_results

{% if var('include_equities', false) %}
UNION ALL

SELECT
    domain,
    entity_id,
    metric_name,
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
    period_end_date,
    fiscal_year,
    fiscal_period,
    report_date
FROM eq_atl_results
{% endif %}
