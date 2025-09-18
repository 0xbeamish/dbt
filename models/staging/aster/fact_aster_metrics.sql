{{
    config(
        materialized="table",
        snowflake_warehouse="ASTER"
    )
}}

WITH aster_perp_v1 AS (
    SELECT
        TO_DATE(EXTRACTION_DATE) AS date,
        elem.value:"symbol"::string AS original_symbol,
        SPLIT_PART(REGEXP_REPLACE(elem.value:"symbol"::string, '([A-Z0-9]+)(USDT|USD)$', '\\1-\\2'), '-', 1) AS base_asset,
        SPLIT_PART(REGEXP_REPLACE(elem.value:"symbol"::string, '([A-Z0-9]+)(USDT|USD)$', '\\1-\\2'), '-', 2) AS quote_asset,
        elem.value:"quoteVolume"::float AS volume,
        elem.value:"count"::int AS trades,
        NULL::float AS open_interest
    FROM {{ source("PROD_LANDING", "raw_aster_ticker_stats") }} t,
    LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) AS elem
),

aster_perp_v2 AS (
    SELECT
        TO_DATE(EXTRACTION_DATE) AS date,
        elem.value:"symbol"::string AS original_symbol,
        elem.value:"baseAsset"::string AS base_asset,
        COALESCE(elem.value:"qouteAsset"::string, elem.value:"quoteAsset"::string, 'USD') AS quote_asset,
        COALESCE(elem.value:"qutoVol"::float, elem.value:"quoteVol"::float, 0.0) AS volume,
        NULL::int AS trades,
        elem.value:"openInterest"::float AS open_interest
    FROM {{ source("PROD_LANDING", "raw_aster_v2_ticker_stats") }} t,
    LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) AS elem
),

aster_spot AS (
    SELECT
        TO_DATE(EXTRACTION_DATE) AS date,
        elem.value:"symbol"::string AS original_symbol,
        elem.value:"baseAsset"::string AS base_asset,
        elem.value:"quoteAsset"::string AS quote_asset,
        elem.value:"quoteVolume"::float AS volume,
        NULL::int AS trades,
        NULL::float AS open_interest
    FROM {{ source("PROD_LANDING", "raw_aster_spot_ticker_stats") }} t,
    LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) AS elem
),

combined AS (
    SELECT date, 'perp' AS product, base_asset, quote_asset, volume, trades, open_interest FROM aster_perp_v1
    UNION ALL
    SELECT date, 'perp' AS product, base_asset, quote_asset, volume, trades, open_interest FROM aster_perp_v2
    UNION ALL
    SELECT date, 'spot' AS product, base_asset, quote_asset, volume, trades, open_interest FROM aster_spot
)

SELECT
    date,
    product,
    base_asset,
    SUM(volume) AS volume,
    SUM(COALESCE(trades,0)) AS total_trades
FROM combined
GROUP BY date, product, base_asset
ORDER BY date, base_asset
