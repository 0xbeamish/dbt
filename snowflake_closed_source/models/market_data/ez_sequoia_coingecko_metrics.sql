{{ 
    config(
        materialized="table",
        snowflake_warehouse='COMMON',
        database="market_data",
        schema="core",
        alias="ez_metrics",
    )
}}
SELECT 
    a.date,
    a.coingecko_id AS coingecko_id,
    b.token_symbol AS symbol,
    b.token_name AS name,
    a.shifted_token_price_usd AS daily_price,
    a.shifted_token_market_cap AS daily_market_cap,
    a.shifted_token_h24_volume_usd AS daily_volume
FROM PC_DBT_DB.PROD.FACT_COINGECKO_TOKEN_DATE_ADJUSTED_GOLD a
LEFT JOIN PC_DBT_DB.PROD.FACT_COINGECKO_TOKEN_METADATA b
    ON a.coingecko_id = b.coingecko_token_id