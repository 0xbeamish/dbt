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
    SELECT column1 as METRIC_NAME FROM VALUES
        ('CIRCULATING_SUPPLY_NATIVE'),
        ('OUTSTANDING_SUPPLY_NATIVE'),
        ('TWITTER_FOLLOWERS'),
        ('TOTAL_SUPPLY_NATIVE'),
        ('TOTAL_ISSUANCE_NATIVE'),
        ('BLOCK_COUNT'),
        ('STABLECOIN_MC')
),

metric_classifications AS (
    SELECT
        UPPER(name) as metric_name,
        CASE
            WHEN aggregation_type = 'SUM' AND granularity = 'DAY' THEN 'flow'
            WHEN aggregation_type = 'SUM' AND granularity = 'WEEK' THEN 'weekly_native'
            WHEN aggregation_type = 'SUM' AND granularity = 'MONTH' THEN 'monthly_native'
            ELSE 'snapshot'
        END as metric_type
    FROM {{ source('ARTEMIS_REPLICATED', 'CORE_CATALOGMETRICS') }}
    WHERE aggregation_type IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY UPPER(name)
        ORDER BY CASE aggregation_type WHEN 'SUM' THEN 1 WHEN 'AVERAGE' THEN 2 ELSE 3 END,
                 CASE granularity WHEN 'DAY' THEN 1 WHEN 'WEEK' THEN 2 WHEN 'MONTH' THEN 3 ELSE 4 END
    ) = 1
),

top_protocols AS (
    SELECT DISTINCT ARTEMIS_ID
    FROM {{ ref('all_asset_metric_metadata') }}
),

-- Source 1: Protocol/chain metrics
protocol_data AS (
    SELECT
        'protocol' as domain,
        a.ARTEMIS_ID as entity_id,
        a.METRIC_NAME,
        a.METRIC_VALUE,
        a.DATE,
        COALESCE(mc.metric_type, 'snapshot') as metric_type
    FROM {{ ref('all_asset_metrics') }} a
    JOIN top_protocols t ON a.ARTEMIS_ID = t.ARTEMIS_ID
    LEFT JOIN metric_classifications mc ON UPPER(a.METRIC_NAME) = mc.metric_name
    WHERE a.METRIC_VALUE IS NOT NULL
      AND a.METRIC_VALUE > 0
      AND a.METRIC_NAME NOT IN (SELECT METRIC_NAME FROM excluded_metrics)
      AND a.METRIC_NAME NOT LIKE '%BLOCK_TIME%'
),

-- Source 2: Stablecoin per-chain metrics
stablecoin_data AS (
    SELECT
        'stablecoin_per_chain' as domain,
        SYMBOL || ':' || CHAIN as entity_id,
        METRIC_NAME,
        METRIC_VALUE,
        DATE,
        CASE METRIC_NAME
            WHEN 'STABLECOIN_DAU' THEN 'snapshot'
            WHEN 'ARTEMIS_STABLECOIN_DAU' THEN 'snapshot'
            WHEN 'P2P_STABLECOIN_DAU' THEN 'snapshot'
            WHEN 'STABLECOIN_AVG_TXN_VALUE' THEN 'snapshot'
            WHEN 'ARTEMIS_STABLECOIN_AVG_TXN_VALUE' THEN 'snapshot'
            WHEN 'P2P_STABLECOIN_AVG_TXN_VALUE' THEN 'snapshot'
            WHEN 'STABLECOIN_SUPPLY' THEN 'snapshot'
            WHEN 'P2P_STABLECOIN_SUPPLY' THEN 'snapshot'
            WHEN 'STABLECOIN_TRANSFER_VOLUME' THEN 'flow'
            WHEN 'STABLECOIN_DAILY_TXNS' THEN 'flow'
            WHEN 'ARTEMIS_STABLECOIN_TRANSFER_VOLUME' THEN 'flow'
            WHEN 'ARTEMIS_STABLECOIN_DAILY_TXNS' THEN 'flow'
            WHEN 'P2P_STABLECOIN_TRANSFER_VOLUME' THEN 'flow'
            WHEN 'P2P_STABLECOIN_DAILY_TXNS' THEN 'flow'
            ELSE 'snapshot'
        END as metric_type
    FROM (
        SELECT DATE, CHAIN, SYMBOL,
            STABLECOIN_DAU::FLOAT as STABLECOIN_DAU,
            STABLECOIN_TRANSFER_VOLUME::FLOAT as STABLECOIN_TRANSFER_VOLUME,
            STABLECOIN_DAILY_TXNS::FLOAT as STABLECOIN_DAILY_TXNS,
            STABLECOIN_AVG_TXN_VALUE::FLOAT as STABLECOIN_AVG_TXN_VALUE,
            ARTEMIS_STABLECOIN_DAU::FLOAT as ARTEMIS_STABLECOIN_DAU,
            ARTEMIS_STABLECOIN_TRANSFER_VOLUME::FLOAT as ARTEMIS_STABLECOIN_TRANSFER_VOLUME,
            ARTEMIS_STABLECOIN_DAILY_TXNS::FLOAT as ARTEMIS_STABLECOIN_DAILY_TXNS,
            ARTEMIS_STABLECOIN_AVG_TXN_VALUE::FLOAT as ARTEMIS_STABLECOIN_AVG_TXN_VALUE,
            P2P_STABLECOIN_DAU::FLOAT as P2P_STABLECOIN_DAU,
            P2P_STABLECOIN_TRANSFER_VOLUME::FLOAT as P2P_STABLECOIN_TRANSFER_VOLUME,
            P2P_STABLECOIN_DAILY_TXNS::FLOAT as P2P_STABLECOIN_DAILY_TXNS,
            P2P_STABLECOIN_AVG_TXN_VALUE::FLOAT as P2P_STABLECOIN_AVG_TXN_VALUE,
            STABLECOIN_SUPPLY::FLOAT as STABLECOIN_SUPPLY,
            P2P_STABLECOIN_SUPPLY::FLOAT as P2P_STABLECOIN_SUPPLY
        FROM {{ source('COMMON_CORE', 'EZ_STABLECOIN_METRICS') }}
    )
    UNPIVOT (
        METRIC_VALUE FOR METRIC_NAME IN (
            STABLECOIN_DAU,
            STABLECOIN_TRANSFER_VOLUME,
            STABLECOIN_DAILY_TXNS,
            STABLECOIN_AVG_TXN_VALUE,
            ARTEMIS_STABLECOIN_DAU,
            ARTEMIS_STABLECOIN_TRANSFER_VOLUME,
            ARTEMIS_STABLECOIN_DAILY_TXNS,
            ARTEMIS_STABLECOIN_AVG_TXN_VALUE,
            P2P_STABLECOIN_DAU,
            P2P_STABLECOIN_TRANSFER_VOLUME,
            P2P_STABLECOIN_DAILY_TXNS,
            P2P_STABLECOIN_AVG_TXN_VALUE,
            STABLECOIN_SUPPLY,
            P2P_STABLECOIN_SUPPLY
        )
    )
    WHERE METRIC_VALUE IS NOT NULL
      AND METRIC_VALUE > 0
),

-- Source 3: Equities (quarterly filings, keyed by REPORT_DATE, treated as snapshot)
-- Intentionally no VALUE > 0 filter: negative values are meaningful for equities
-- (e.g., record net loss is a valid ATH for that metric)
equities_data AS (
    SELECT
        'equity' as domain,
        TICKER as entity_id,
        ARTEMIS_METRIC as METRIC_NAME,
        VALUE as METRIC_VALUE,
        REPORT_DATE as DATE,
        'snapshot' as metric_type
    FROM {{ source('GOLD_EQUITIES', 'FACT_EQUITIES_INTERNAL_FINANCIAL_METRICS') }}
    WHERE FISCAL_PERIOD IN ('Q1','Q2','Q3','Q4')
      AND VALUE IS NOT NULL
),

-- Union all sources into common schema
all_source_data AS (
    SELECT * FROM protocol_data
    UNION ALL
    SELECT * FROM stablecoin_data
    UNION ALL
    SELECT * FROM equities_data
),

-- Run ATH detection across all domains in one pass
{{ detect_ath(
    source_cte='all_source_data',
    group_cols=['domain', 'entity_id', 'METRIC_NAME'],
    value_col='METRIC_VALUE',
    date_col='DATE',
    metric_type_col='metric_type',
    horizons=['daily', 'weekly', 'monthly', 'quarterly', 'yearly']
) }},

-- Enrich equities results with filing-specific columns
equities_enriched AS (
    SELECT
        r.*,
        f.PERIOD_END_DATE as period_date,
        f.REPORT_DATE as detected_date,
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

-- Final output: non-equities + enriched equities
SELECT
    domain,
    entity_id,
    METRIC_NAME,
    metric_type,
    horizon,
    new_value,
    new_date,
    previous_ath_value,
    previous_ath_date,
    percent_above_previous,
    is_complete,
    missing_only_last_day,
    NULL as period_date,
    NULL as detected_date,
    NULL::INT as fiscal_year,
    NULL::VARCHAR as fiscal_period
FROM ath_results
WHERE domain != 'equity'

UNION ALL

SELECT
    domain,
    entity_id,
    METRIC_NAME,
    metric_type,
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
