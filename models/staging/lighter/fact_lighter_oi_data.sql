{{ config(
    materialized="table",
    snowflake_warehouse="LIGHTER"
) }}


WITH flattened_data AS (
    SELECT 
        EXTRACTION_DATE::DATE as date,
        f.value:symbol::STRING as symbol,
        f.value:open_interest::FLOAT as open_interest,
        f.value:last_trade_price::FLOAT as last_price,
        f.value:daily_trades_count::INT as daily_trades,
        f.value:daily_base_token_volume::FLOAT as daily_volume,
        f.value:status::STRING as status
    FROM LANDING_DATABASE.PROD_LANDING.raw_lighter_daily_order_book_stats,
    LATERAL FLATTEN(input => PARSE_JSON(SOURCE_JSON)) f
    WHERE f.value:status::STRING = 'active'
)
SELECT 
    symbol,
    date,
    open_interest,
    last_price,
    (open_interest * last_price) as oi_notional_value,
    daily_trades,
    daily_volume
FROM flattened_data
WHERE date = (SELECT MAX(date) FROM flattened_data)
ORDER BY open_interest DESC