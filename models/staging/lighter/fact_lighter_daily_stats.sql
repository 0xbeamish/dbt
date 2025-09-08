{{ config(
    materialized="table",
    snowflake_warehouse="LIGHTER"
) }}

WITH parsed AS (
  SELECT
    EXTRACTION_DATE::date AS date,
    f.value:"symbol"::string AS symbol,
    f.value:"daily_trades_count"::number AS trade_count,
    f.value:"daily_quote_token_volume"::float AS volume
  FROM LANDING_DATABASE.PROD_LANDING.RAW_LIGHTER_DAILY_STATS t,
       LATERAL FLATTEN(input => t.SOURCE_JSON:"order_book_stats") f
)
SELECT date, symbol, trade_count, volume
FROM parsed
ORDER BY date, symbol