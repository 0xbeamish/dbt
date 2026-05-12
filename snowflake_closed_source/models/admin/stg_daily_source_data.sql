{{
    config(
        materialized="view",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

{#
    Shared daily source data for datapoints models.
    Provides raw daily metric values for protocols and stablecoins.
    No classification or exclusion filters — consumers apply their own.

    Grain: (domain, entity_id, metric_name, date)
#}

WITH

protocol_data AS (
    SELECT
        'protocol' AS domain,
        a.ARTEMIS_ID AS entity_id,
        a.metric_name,
        a.DATE,
        a.METRIC_VALUE
    FROM {{ ref('all_asset_metrics') }} a
    WHERE a.METRIC_VALUE IS NOT NULL
      AND a.METRIC_VALUE > 0
      -- Exclude today's partial data. DAT pipelines (build_dat_metrics)
      -- forward-fill holdings and use intraday share/token prices, so
      -- today's row exists for entities like mara/EQ_MARKET_CAP before
      -- EOD UTC has locked the value. Aligns with detect_extreme.sql's
      -- cmp_date_expr='CURRENT_DATE() - 1' — the flag is keyed on
      -- yesterday, so the sparkline must be too.
      AND a.DATE < CURRENT_DATE()
),

stablecoin_data AS (
    SELECT
        'stablecoin_per_chain' AS domain,
        SYMBOL || ':' || CHAIN AS entity_id,
        metric_name,
        DATE,
        METRIC_VALUE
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
        METRIC_VALUE FOR metric_name IN (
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
      -- See note in protocol_data above: stay aligned with
      -- detect_extreme.sql's cmp_date = CURRENT_DATE() - 1.
      AND DATE < CURRENT_DATE()
)

SELECT domain, entity_id, metric_name, DATE, METRIC_VALUE
FROM protocol_data
UNION ALL
SELECT domain, entity_id, metric_name, DATE, METRIC_VALUE
FROM stablecoin_data
