{{
    config(
        materialized="view",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

{#
    Shared classified source data for ATH, ATL, and trend detection models.
    Provides daily metric values enriched with metric_type and unit from the catalog.
    Filters to top protocols only. No excluded_metrics — consumers apply their own.

    Grain: (domain, entity_id, metric_name, date)
#}

WITH

metric_classifications AS (
    SELECT
        UPPER(name) AS metric_name,
        CASE
            WHEN aggregation_type = 'SUM' AND granularity = 'DAY'   THEN 'flow'
            WHEN aggregation_type = 'SUM' AND granularity = 'WEEK'  THEN 'weekly_native'
            WHEN aggregation_type = 'SUM' AND granularity = 'MONTH' THEN 'monthly_native'
            ELSE 'snapshot'
        END AS metric_type,
        unit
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

protocol_data AS (
    SELECT
        'protocol' AS domain,
        a.ARTEMIS_ID AS entity_id,
        a.METRIC_NAME,
        a.METRIC_VALUE,
        a.DATE,
        COALESCE(mc.metric_type, 'snapshot') AS metric_type,
        COALESCE(mc.unit, 'NOMINAL') AS unit
    FROM {{ ref('all_asset_metrics') }} a
    INNER JOIN top_protocols t ON a.ARTEMIS_ID = t.ARTEMIS_ID
    LEFT JOIN metric_classifications mc ON UPPER(a.METRIC_NAME) = mc.metric_name
    WHERE a.METRIC_VALUE IS NOT NULL
      AND a.METRIC_VALUE > 0
      {# Excludes equities/index aggregators that are registered as
         protocol upstream but have no crypto-native metrics — they'd
         otherwise surface on the crypto Insights pages and misrepresent
         the page's domain. See crypto_excluded_protocol_entities for
         the curated list and rationale per entity. #}
      AND LOWER(a.ARTEMIS_ID) NOT IN (SELECT column1 FROM {{ crypto_excluded_protocol_entities() }})
),

stablecoin_data AS (
    SELECT
        'stablecoin_per_chain' AS domain,
        SYMBOL || ':' || CHAIN AS entity_id,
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
        END AS metric_type,
        CASE METRIC_NAME
            WHEN 'STABLECOIN_TRANSFER_VOLUME'         THEN 'CURRENCY'
            WHEN 'ARTEMIS_STABLECOIN_TRANSFER_VOLUME' THEN 'CURRENCY'
            WHEN 'P2P_STABLECOIN_TRANSFER_VOLUME'     THEN 'CURRENCY'
            WHEN 'STABLECOIN_AVG_TXN_VALUE'           THEN 'CURRENCY'
            WHEN 'ARTEMIS_STABLECOIN_AVG_TXN_VALUE'   THEN 'CURRENCY'
            WHEN 'P2P_STABLECOIN_AVG_TXN_VALUE'       THEN 'CURRENCY'
            WHEN 'STABLECOIN_SUPPLY'                   THEN 'CURRENCY'
            WHEN 'P2P_STABLECOIN_SUPPLY'               THEN 'CURRENCY'
            ELSE 'NOMINAL'
        END AS unit
    FROM (
        SELECT DATE, CHAIN, SYMBOL,
            STABLECOIN_DAU::FLOAT AS STABLECOIN_DAU,
            STABLECOIN_TRANSFER_VOLUME::FLOAT AS STABLECOIN_TRANSFER_VOLUME,
            STABLECOIN_DAILY_TXNS::FLOAT AS STABLECOIN_DAILY_TXNS,
            STABLECOIN_AVG_TXN_VALUE::FLOAT AS STABLECOIN_AVG_TXN_VALUE,
            ARTEMIS_STABLECOIN_DAU::FLOAT AS ARTEMIS_STABLECOIN_DAU,
            ARTEMIS_STABLECOIN_TRANSFER_VOLUME::FLOAT AS ARTEMIS_STABLECOIN_TRANSFER_VOLUME,
            ARTEMIS_STABLECOIN_DAILY_TXNS::FLOAT AS ARTEMIS_STABLECOIN_DAILY_TXNS,
            ARTEMIS_STABLECOIN_AVG_TXN_VALUE::FLOAT AS ARTEMIS_STABLECOIN_AVG_TXN_VALUE,
            P2P_STABLECOIN_DAU::FLOAT AS P2P_STABLECOIN_DAU,
            P2P_STABLECOIN_TRANSFER_VOLUME::FLOAT AS P2P_STABLECOIN_TRANSFER_VOLUME,
            P2P_STABLECOIN_DAILY_TXNS::FLOAT AS P2P_STABLECOIN_DAILY_TXNS,
            P2P_STABLECOIN_AVG_TXN_VALUE::FLOAT AS P2P_STABLECOIN_AVG_TXN_VALUE,
            STABLECOIN_SUPPLY::FLOAT AS STABLECOIN_SUPPLY,
            P2P_STABLECOIN_SUPPLY::FLOAT AS P2P_STABLECOIN_SUPPLY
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
)

SELECT domain, entity_id, METRIC_NAME, DATE, METRIC_VALUE, metric_type, unit
FROM protocol_data
UNION ALL
SELECT domain, entity_id, METRIC_NAME, DATE, METRIC_VALUE, metric_type, unit
FROM stablecoin_data
