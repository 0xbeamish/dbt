{{ config(materialized="table", snowflake_warehouse="APTOS") }}

WITH 
    fee_statements AS (
        SELECT
            DATE(fe.block_timestamp) AS date
            , SUM(fe.event_data:storage_fee_octas::float / 1e8) AS storage_fee_native
            , SUM(fe.event_data:storage_fee_refund_octas::float / 1e8) AS storage_fee_refund_native
        FROM {{ source('APTOS_FLIPSIDE', 'fact_events') }} fe
        JOIN {{ source('APTOS_FLIPSIDE', 'fact_transactions') }} ft
            ON fe.tx_hash = ft.tx_hash
        WHERE fe.event_type = '0x1::transaction_fee::FeeStatement'
            AND fe.block_timestamp = ft.block_timestamp
        GROUP BY 1
        )
    , apt_prices as ({{ get_coingecko_price_with_latest("aptos") }})
SELECT
    fs.date
    , fs.storage_fee_native
    , fs.storage_fee_refund_native
    , storage_fee_native * apt_prices.price AS storage_fee
    , storage_fee_refund_native * apt_prices.price AS storage_fee_refund
FROM fee_statements fs
LEFT JOIN apt_prices ON fs.date = apt_prices.date
ORDER BY 1