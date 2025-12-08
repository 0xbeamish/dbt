{{
    config(
        materialized="table",
        snowflake_warehouse="EXTENDED",
    )
}}

WITH max_date AS (
    SELECT
        MAX(extraction_date) AS extraction_date
    FROM {{ source('PROD_LANDING', 'raw_extended_trading_stats') }}
),

flattened_json AS (
    SELECT
        t.extraction_date,
        TO_DATE(d.value:"date"::STRING) AS date,
        d.value:"marketId"::NUMBER AS market_id,
        d.value:"tradingVolume"::FLOAT AS trading_volume,
        d.value:"totalTradingVolume"::FLOAT AS total_trading_volume,
        d.value:"liquidationVolume"::FLOAT AS liquidation_volume,
        d.value:"tradesNum"::NUMBER AS trades_num
    FROM {{ source('PROD_LANDING', 'raw_extended_trading_stats') }} t,
         LATERAL FLATTEN(input => PARSE_JSON(t.SOURCE_JSON):data) d
    WHERE t.extraction_date = (SELECT extraction_date FROM max_date)
)

SELECT
    date,
    market_id,
    trading_volume,
    total_trading_volume,
    liquidation_volume,
    trades_num
FROM flattened_json
ORDER BY date, market_id