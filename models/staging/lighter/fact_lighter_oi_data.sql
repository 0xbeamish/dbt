{{ config(
    materialized="table",
    snowflake_warehouse="LIGHTER"
) }}


WITH flattened_data AS (
    SELECT 
        EXTRACTION_DATE::DATE                           AS extraction_date,
        EXTRACTION_DATE                                 AS extraction_ts,
        f.value:symbol::STRING                          AS symbol,
        f.value:open_interest::FLOAT                    AS open_interest,
        f.value:last_trade_price::FLOAT                 AS last_price,
        f.value:daily_trades_count::INT                 AS daily_trades,
        f.value:daily_base_token_volume::FLOAT          AS daily_volume,
        f.value:status::STRING                          AS status
    FROM LANDING_DATABASE.PROD_LANDING.RAW_LIGHTER_DAILY_ORDER_BOOK_STATS,
         LATERAL FLATTEN(input => PARSE_JSON(SOURCE_JSON)) f
    WHERE f.value:status::STRING = 'active'
),
dedup AS (
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY extraction_date, symbol
            ORDER BY extraction_ts DESC
        ) AS rn
    FROM flattened_data
)
SELECT 
    symbol,
    extraction_date AS date,
    open_interest,
    last_price,
    (open_interest * last_price) AS oi_notional_value,
    daily_trades,
    daily_volume
FROM dedup
WHERE rn = 1
ORDER BY extraction_date DESC, open_interest DESC
