{{
    config(
        materialized="table",
        snowflake_warehouse="ASTER"
    )
}}

WITH aster_perp_v1 AS (
    WITH v1_volume AS (
        SELECT
            TO_DATE(EXTRACTION_DATE) AS date,
            elem.value:"symbol"::string AS original_symbol,
            SPLIT_PART(REGEXP_REPLACE(elem.value:"symbol"::string, '([A-Z0-9]+)(USDT|USD)$', '\\1-\\2'), '-', 1) AS base_asset,
            SPLIT_PART(REGEXP_REPLACE(elem.value:"symbol"::string, '([A-Z0-9]+)(USDT|USD)$', '\\1-\\2'), '-', 2) AS quote_asset,
            elem.value:"quoteVolume"::float AS volume,
            elem.value:"count"::int AS trades
        FROM {{ source("PROD_LANDING", "raw_aster_ticker_stats") }} t,
        LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) AS elem
    ),
    v1_oi AS (
        SELECT
            TO_DATE(EXTRACTION_DATE) AS date,
            elem.value:"symbol"::string AS original_symbol,
            elem.value:"baseAsset"::string AS base_asset,
            elem.value:"quoteAsset"::string AS quote_asset,
            IFF(TO_DATE(EXTRACTION_DATE) < '2025-10-02', NULL, elem.value:"openInterest"::float) AS open_interest
        FROM {{ source("PROD_LANDING", "raw_aster_v1_ticker_stats") }} t,
        LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON)) AS elem
    )
    SELECT
        COALESCE(v.date, o.date) AS date,
        COALESCE(v.original_symbol, o.original_symbol) AS original_symbol,
        COALESCE(v.base_asset, o.base_asset) AS base_asset,
        COALESCE(v.quote_asset, o.quote_asset) AS quote_asset,
        COALESCE(v.volume, 0.0) AS volume,
        COALESCE(v.trades, 0) AS trades,
        COALESCE(o.open_interest, 0.0) AS open_interest
    FROM v1_volume v
    FULL OUTER JOIN v1_oi o
        ON v.date = o.date
       AND v.original_symbol = o.original_symbol
),

aster_perp_v2 AS (
    SELECT
        TO_DATE(EXTRACTION_DATE) AS date,
        elem.value:"symbol"::string AS original_symbol,
        elem.value:"baseAsset"::string AS base_asset,
        COALESCE(elem.value:"qouteAsset"::string, elem.value:"quoteAsset"::string, 'USD') AS quote_asset,
        COALESCE(elem.value:"qutoVol"::float, elem.value:"quoteVol"::float, 0.0) AS volume,
        NULL::int AS trades,
        IFF(TO_DATE(EXTRACTION_DATE) < '2025-10-02', NULL, elem.value:"openInterest"::float) AS open_interest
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
    SUM(COALESCE(trades,0)) AS total_trades,
    SUM(COALESCE(open_interest,0)) AS open_interest
FROM combined
GROUP BY date, product, base_asset
ORDER BY date, base_asset

