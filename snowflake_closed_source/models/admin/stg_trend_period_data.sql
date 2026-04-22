{{
    config(
        materialized="view",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

WITH
{# Business-excluded metrics: non-meaningful for trend detection #}
excluded AS (
    SELECT column1 as METRIC_NAME
    FROM VALUES
        ('BLOCK_COUNT'),
        ('TWITTER_FOLLOWERS'),
        ('CIRCULATING_SUPPLY_NATIVE'),
        ('OUTSTANDING_SUPPLY_NATIVE'),
        ('TOTAL_SUPPLY_NATIVE'),
        ('TOTAL_STAKED_NATIVE'),
        ('TOTAL_STAKED'),
        ('STABLECOIN_TOTAL_SUPPLY'),
        ('STABLECOIN_TOTAL_SUPPLY_ADJUSTED'),
        ('DEDUPED_STABLECOIN_TRANSFER_VOLUME'),
        ('TOKEN_HOLDER_COUNT'),
        ('BURNS_NATIVE'),
        ('NEW_USDC_ACCOUNTS'),
        ('LOCKED_SUPPLY_NATIVE')
),

params AS (
    SELECT SYSDATE()::DATE - 1 as cmp_date
),

metric_classifications AS (
    SELECT
        UPPER(name) as metric_name,
        CASE
            WHEN aggregation_type = 'SUM' AND granularity = 'DAY'   THEN 'flow'
            WHEN aggregation_type = 'SUM' AND granularity = 'WEEK'  THEN 'weekly_native'
            WHEN aggregation_type = 'SUM' AND granularity = 'MONTH' THEN 'monthly_native'
            ELSE 'snapshot'
        END as metric_type
    FROM {{ source('ARTEMIS_REPLICATED', 'CORE_CATALOGMETRICS') }}
    WHERE aggregation_type IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY UPPER(name)
        ORDER BY
            CASE aggregation_type WHEN 'SUM' THEN 1 WHEN 'AVERAGE' THEN 2 ELSE 3 END,
            CASE granularity WHEN 'DAY' THEN 1 WHEN 'WEEK' THEN 2 WHEN 'MONTH' THEN 3 ELSE 4 END
    ) = 1
),

top_protocols AS (
    SELECT DISTINCT ARTEMIS_ID
    FROM {{ ref('all_asset_metric_metadata') }}
),

protocol_data AS (
    SELECT
        'protocol' as domain,
        a.ARTEMIS_ID as entity_id,
        a.METRIC_NAME,
        a.METRIC_VALUE,
        a.DATE,
        COALESCE(mc.metric_type, 'snapshot') as metric_type
    FROM {{ ref('all_asset_metrics') }} a
    INNER JOIN top_protocols t
        ON a.ARTEMIS_ID = t.ARTEMIS_ID
    LEFT JOIN metric_classifications mc
        ON UPPER(a.METRIC_NAME) = mc.metric_name
    WHERE a.METRIC_VALUE IS NOT NULL
      AND a.METRIC_VALUE > 0
      AND UPPER(a.METRIC_NAME) NOT IN (SELECT METRIC_NAME FROM excluded)
      AND a.METRIC_NAME NOT LIKE 'CUMULATIVE%'
      AND a.METRIC_NAME NOT LIKE '%BLOCK_TIME%'
),

stablecoin_data AS (
    SELECT
        'stablecoin_per_chain' as domain,
        SYMBOL || ':' || CHAIN as entity_id,
        METRIC_NAME,
        METRIC_VALUE,
        DATE,
        CASE METRIC_NAME
            WHEN 'STABLECOIN_DAU'                    THEN 'snapshot'
            WHEN 'ARTEMIS_STABLECOIN_DAU'            THEN 'snapshot'
            WHEN 'P2P_STABLECOIN_DAU'                THEN 'snapshot'
            WHEN 'STABLECOIN_AVG_TXN_VALUE'          THEN 'snapshot'
            WHEN 'ARTEMIS_STABLECOIN_AVG_TXN_VALUE'  THEN 'snapshot'
            WHEN 'P2P_STABLECOIN_AVG_TXN_VALUE'      THEN 'snapshot'
            WHEN 'STABLECOIN_SUPPLY'                  THEN 'snapshot'
            WHEN 'P2P_STABLECOIN_SUPPLY'              THEN 'snapshot'
            WHEN 'STABLECOIN_TRANSFER_VOLUME'         THEN 'flow'
            WHEN 'STABLECOIN_DAILY_TXNS'              THEN 'flow'
            WHEN 'ARTEMIS_STABLECOIN_TRANSFER_VOLUME' THEN 'flow'
            WHEN 'ARTEMIS_STABLECOIN_DAILY_TXNS'      THEN 'flow'
            WHEN 'P2P_STABLECOIN_TRANSFER_VOLUME'     THEN 'flow'
            WHEN 'P2P_STABLECOIN_DAILY_TXNS'          THEN 'flow'
            ELSE 'snapshot'
        END as metric_type
    FROM (
        SELECT
            DATE,
            CHAIN,
            SYMBOL,
            STABLECOIN_DAU::FLOAT                    as STABLECOIN_DAU,
            STABLECOIN_TRANSFER_VOLUME::FLOAT        as STABLECOIN_TRANSFER_VOLUME,
            STABLECOIN_DAILY_TXNS::FLOAT             as STABLECOIN_DAILY_TXNS,
            STABLECOIN_AVG_TXN_VALUE::FLOAT          as STABLECOIN_AVG_TXN_VALUE,
            ARTEMIS_STABLECOIN_DAU::FLOAT            as ARTEMIS_STABLECOIN_DAU,
            ARTEMIS_STABLECOIN_TRANSFER_VOLUME::FLOAT as ARTEMIS_STABLECOIN_TRANSFER_VOLUME,
            ARTEMIS_STABLECOIN_DAILY_TXNS::FLOAT     as ARTEMIS_STABLECOIN_DAILY_TXNS,
            ARTEMIS_STABLECOIN_AVG_TXN_VALUE::FLOAT  as ARTEMIS_STABLECOIN_AVG_TXN_VALUE,
            P2P_STABLECOIN_DAU::FLOAT                as P2P_STABLECOIN_DAU,
            P2P_STABLECOIN_TRANSFER_VOLUME::FLOAT    as P2P_STABLECOIN_TRANSFER_VOLUME,
            P2P_STABLECOIN_DAILY_TXNS::FLOAT         as P2P_STABLECOIN_DAILY_TXNS,
            P2P_STABLECOIN_AVG_TXN_VALUE::FLOAT      as P2P_STABLECOIN_AVG_TXN_VALUE,
            STABLECOIN_SUPPLY::FLOAT                  as STABLECOIN_SUPPLY,
            P2P_STABLECOIN_SUPPLY::FLOAT              as P2P_STABLECOIN_SUPPLY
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

base_data AS (
    SELECT domain, entity_id, METRIC_NAME, DATE, METRIC_VALUE, metric_type
    FROM protocol_data
    WHERE DATE <= (SELECT cmp_date FROM params)

    UNION ALL

    SELECT domain, entity_id, METRIC_NAME, DATE, METRIC_VALUE, metric_type
    FROM stablecoin_data
    WHERE DATE <= (SELECT cmp_date FROM params)
),

{# Lookback windows sized to ~5x minimum streak length per horizon:
     weekly:    -20 weeks  -> max detectable streak of ~19 (min required: 4)
     monthly:   -18 months -> max detectable streak of ~17 (min required: 4)
     quarterly: -3 years   -> max detectable streak of ~11 (min required: 3) #}
horizons AS (
    SELECT
        column1 as horizon,
        CASE column1
            WHEN 'weekly'    THEN DATEADD('week', -20, cmp_date)
            WHEN 'monthly'   THEN DATEADD('month', -18, cmp_date)
            WHEN 'quarterly' THEN DATEADD('year', -3, cmp_date)
        END as lookback
    FROM VALUES ('weekly'), ('monthly'), ('quarterly')
    CROSS JOIN params
),

period_data_raw AS (
    SELECT
        b.domain,
        b.entity_id,
        b.METRIC_NAME,
        b.metric_type,
        h.horizon,
        CASE h.horizon
            WHEN 'weekly'    THEN DATE_TRUNC('week', b.DATE)
            WHEN 'monthly'   THEN DATE_TRUNC('month', b.DATE)
            WHEN 'quarterly' THEN DATE_TRUNC('quarter', b.DATE)
        END as period_start,
        CASE
            WHEN b.metric_type = 'snapshot' THEN AVG(b.METRIC_VALUE)
            ELSE SUM(b.METRIC_VALUE)
        END as period_value
    FROM base_data b
    CROSS JOIN horizons h
    WHERE b.DATE >= h.lookback
    GROUP BY
        b.domain,
        b.entity_id,
        b.METRIC_NAME,
        b.metric_type,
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
