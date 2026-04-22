{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

{#
    For each acceleration flag in AGG_TREND_ACCEL, join back to the source metric
    tables to produce one row per daily data point. Full history — no date
    window applied.

    Grain: (domain, entity_id, metric, flag, datapoint_date)
#}

WITH

accel_flags AS (
    SELECT
        domain,
        entity_id,
        metric,
        metric_type,
        flag,
        duration,
        start_value,
        end_value,
        date_range
    FROM {{ ref('agg_trend_accel') }}
),

protocol_data AS (
    SELECT
        'protocol' AS domain,
        a.ARTEMIS_ID AS entity_id,
        a.METRIC_NAME,
        a.DATE,
        a.METRIC_VALUE
    FROM {{ ref('all_asset_metrics') }} a
    WHERE a.METRIC_VALUE IS NOT NULL
      AND a.METRIC_VALUE > 0
),

stablecoin_data AS (
    SELECT
        'stablecoin_per_chain' AS domain,
        SYMBOL || ':' || CHAIN AS entity_id,
        METRIC_NAME,
        DATE,
        METRIC_VALUE
    FROM (
        SELECT
            DATE,
            CHAIN,
            SYMBOL,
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
),

all_source_data AS (
    SELECT domain, entity_id, METRIC_NAME, DATE, METRIC_VALUE
    FROM protocol_data
    UNION ALL
    SELECT domain, entity_id, METRIC_NAME, DATE, METRIC_VALUE
    FROM stablecoin_data
)

SELECT
    f.domain,
    f.entity_id,
    f.metric,
    f.metric_type,
    f.flag,
    f.duration,
    f.start_value,
    f.end_value,
    f.date_range,
    d.DATE AS datapoint_date,
    d.METRIC_VALUE AS datapoint_value
FROM accel_flags f
INNER JOIN all_source_data d
    ON f.domain = d.domain
    AND f.entity_id = d.entity_id
    AND f.metric = d.METRIC_NAME
