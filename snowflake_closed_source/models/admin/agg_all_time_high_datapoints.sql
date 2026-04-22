{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

{#
    For each ATH flag in AGG_ALL_TIME_HIGH (protocols + stablecoins only),
    join back to the source metric tables to produce one row per daily data point.
    Full history — no date window applied.

    Grain: (domain, entity_id, metric_name, horizon, date) — one row per data point per flag.
    Duplicates across horizons are intentional (the same entity+metric can have ATH flags
    at daily, weekly, monthly, etc. horizons; each gets its own copy of the data points).
#}

WITH

-- ATH flags for protocols and stablecoins only (exclude equities)
ath_flags AS (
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
        percent_above_previous
    FROM {{ ref('agg_all_time_high') }}
    WHERE domain IN ('protocol', 'stablecoin_per_chain')
),

-- Source 1: Protocol daily metric values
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

-- Source 2: Stablecoin per-chain daily metric values (unpivot wide → long)
stablecoin_data AS (
    SELECT
        'stablecoin_per_chain' AS domain,
        SYMBOL || ':' || CHAIN AS entity_id,
        METRIC_NAME,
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

-- Union both sources into common schema
all_source_data AS (
    SELECT domain, entity_id, METRIC_NAME, DATE, METRIC_VALUE
    FROM protocol_data
    UNION ALL
    SELECT domain, entity_id, METRIC_NAME, DATE, METRIC_VALUE
    FROM stablecoin_data
)

-- Join each ATH flag to its full daily history
SELECT
    f.domain,
    f.entity_id,
    f.METRIC_NAME,
    f.metric_type,
    f.horizon,
    f.new_value,
    f.new_date,
    f.previous_ath_value,
    f.previous_ath_date,
    f.percent_above_previous,
    d.DATE AS datapoint_date,
    d.METRIC_VALUE AS datapoint_value
FROM ath_flags f
INNER JOIN all_source_data d
    ON f.domain = d.domain
    AND f.entity_id = d.entity_id
    AND f.METRIC_NAME = d.METRIC_NAME
ORDER BY
    f.domain,
    f.entity_id,
    f.METRIC_NAME,
    f.horizon,
    d.DATE
