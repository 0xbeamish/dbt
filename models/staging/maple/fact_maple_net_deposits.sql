{{
    config(
        materialized="table",
        snowflake_warehouse="MAPLE",
    )
}}

WITH 
    deposits AS (
        SELECT
            DATE(ez.block_timestamp) AS date
            , ca.pool_name
            , ca.asset AS token
            , ca.asset_id AS token_address
            , ez.contract_address
            , ez.origin_from_address AS depositor
            , SUM(((ez.decoded_log:assets_::float)/POW(10,ca.decimals))) AS deposit_native
        FROM {{source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs')}} ez 
        JOIN {{source('MANUAL_STATIC_TABLES', 'maple_contract_addresses')}} ca ON LOWER(ez.contract_address) = LOWER(ca.pool_id)
        WHERE 1=1 
            AND ez.contract_name IN ('AQRU Maple Pool USDC1',
                                     'Blue Chip USDC',
                                     'High Yield Corporate Loan USDC1',
                                     'High Yield Secured Lending Maple Pool USDC1',
                                     'Laser Maple Pool USDC.k1',
                                     'M11 Credit Maple Pool USDC3',
                                     'M11 Credit Maple Pool WETH1',
                                     'Maple Cash USDC1',
                                     'Maple Cash USDT1',
                                     'Maple Lend + Long USDC1',
                                     'Osprey Maple Pool USDC1',
                                     'Syrup USDC',
                                     'Syrup USDT'
                                     )
        
            AND event_name = 'Deposit'
        GROUP BY 1, 2, 3, 4, 5, 6
    )
    , withdrawals AS (
        SELECT
            DATE(ez.block_timestamp) AS date
            , ca.pool_name
            , ca.asset AS token
            , ca.asset_id AS token_address
            , ez.contract_address
            , ez.origin_from_address AS withdrawer
            , SUM(((ez.decoded_log:assets_::float)/POW(10,ca.decimals))) AS withdrawal_native
        FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }} ez 
        JOIN {{source('MANUAL_STATIC_TABLES', 'maple_contract_addresses')}} ca ON LOWER(ez.contract_address) = LOWER(ca.pool_id)
        WHERE 1=1 
            AND ez.contract_name IN ('AQRU Maple Pool USDC1',
                                     'Blue Chip USDC',
                                     'High Yield Corporate Loan USDC1',
                                     'High Yield Secured Lending Maple Pool USDC1',
                                     'Laser Maple Pool USDC.k1',
                                     'M11 Credit Maple Pool USDC3',
                                     'M11 Credit Maple Pool WETH1',
                                     'Maple Cash USDC1',
                                     'Maple Cash USDT1',
                                     'Maple Lend + Long USDC1',
                                     'Osprey Maple Pool USDC1',
                                     'Syrup USDC',
                                     'Syrup USDT'
                                     )
        
            AND event_name = 'Withdraw'
        GROUP BY 1, 2, 3, 4, 5, 6
    )
    , deposits_withdrawals AS (
        SELECT
            COALESCE(d.date, w.date) AS date, 
            COALESCE(d.pool_name, w.pool_name) AS pool_name,
            COALESCE(d.token, w.token) AS token,
            COALESCE(d.token_address, w.token_address) AS token_address,
            COALESCE(d.depositor, w.withdrawer) AS user,
            COALESCE(d.deposit_native, 0) AS deposit_native,
            COALESCE(w.withdrawal_native, 0) AS withdrawal_native,
        FROM deposits d 
        FULL JOIN withdrawals w
            ON 1=1
            AND d.date = w.date
            AND d.pool_name = w.pool_name
            AND d.token = w.token
            AND d.token_address = w.token_address
    )

SELECT 
    dw.date
    , dw.pool_name
    , dw.token
    , dw.token_address
    , dw.user
    , dw.deposit_native
    , dw.deposit_native * eph.price AS deposit
    , dw.withdrawal_native
    , dw.withdrawal_native * eph.price AS withdrawal
FROM deposits_withdrawals dw
LEFT JOIN {{source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly')}} eph
    ON 1=1
    AND LOWER(eph.token_address) = LOWER(dw.token_address)
    AND eph.hour = DATE_TRUNC('hour', dw.date)
ORDER BY 1 DESC