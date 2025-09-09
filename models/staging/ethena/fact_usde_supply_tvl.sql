{{config(materialized="table", snowflake_warehouse="ETHENA")}}

WITH 
    mint_txs AS (
        SELECT DISTINCT LOWER(tx_hash) AS tx_hash
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_decoded_event_logs") }}
        WHERE LOWER(contract_address) IN (
            LOWER('0x2cc440b721d2cafd6d64908d6d8c4acc57f8afc3'), --Mint and Redeem v1
            LOWER('0xe3490297a08d6fC8Da46Edb7B6142E4F461b62D3') -- Mint and Redeem v2
        )
        AND event_name = 'Mint'
    )
    , redeem_txs AS (
        SELECT DISTINCT LOWER(tx_hash) AS tx_hash
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_decoded_event_logs") }}
        WHERE LOWER(contract_address) IN (
            LOWER('0x2cc440b721d2cafd6d64908d6d8c4acc57f8afc3'), --Mint and Redeem v1
            LOWER('0xe3490297a08d6fC8Da46Edb7B6142E4F461b62D3') -- Mint and Redeem v2
        )
        AND event_name = 'Redeem'
    )
    , mint_transfers AS (
        SELECT 
            block_timestamp
            , LOWER(tx_hash) AS tx_hash
            , LOWER(symbol) AS symbol
            , LOWER(from_address) AS from_address
            , amount
            , amount_usd
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
        WHERE LOWER(tx_hash) IN (SELECT tx_hash FROM mint_txs)
    )
    , redeem_transfers AS (
        SELECT 
            block_timestamp
            , LOWER(tx_hash) AS tx_hash
            , LOWER(symbol) AS symbol
            , LOWER(to_address) AS to_address
            , amount
            , amount_usd
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
        WHERE LOWER(tx_hash) IN (SELECT tx_hash FROM redeem_txs)
    )
    , mints AS (
        SELECT * FROM mint_transfers WHERE from_address = '0x0000000000000000000000000000000000000000'
    )
    , deposits AS (
        SELECT * FROM mint_transfers WHERE from_address <> '0x0000000000000000000000000000000000000000'
    )
    , redemptions AS (
        SELECT * FROM redeem_transfers WHERE to_address = '0x0000000000000000000000000000000000000000'
    )
    , withdrawals AS (
        SELECT * FROM redeem_transfers WHERE to_address <> '0x0000000000000000000000000000000000000000'
    )
    , deposits_by_day AS (
        SELECT 
            DATE(d.block_timestamp) AS date
            , d.symbol
            , SUM(d.amount) AS deposits_native
            , SUM(d.amount) AS deposits
            , AVG(d.amount_usd) AS mean_deposit
            , MEDIAN(d.amount_usd) AS median_deposit
            , SUM(m.amount) AS mints_native
            , SUM(m.amount_usd) AS mints
        FROM deposits d
        JOIN mints m ON d.tx_hash = m.tx_hash AND d.block_timestamp = m.block_timestamp
        GROUP BY 1,2
    )
    , withdrawals_by_day AS (
        SELECT 
            DATE(w.block_timestamp) AS date
            , w.symbol
            , SUM(w.amount) AS withdrawals_native
            , SUM(w.amount_usd) AS withdrawals
            , AVG(w.amount_usd) AS mean_withdrawal
            , MEDIAN(w.amount_usd) AS median_withdrawal
            , SUM(r.amount) AS redemptions_native
            , SUM(r.amount_usd) AS redemptions
        FROM withdrawals w
        JOIN redemptions r ON w.tx_hash = r.tx_hash AND w.block_timestamp = r.block_timestamp
        GROUP BY 1,2
    )
    , deposits_withdrawals AS (
        SELECT 
            COALESCE(d.date, w.date) AS date
            , COALESCE(d.symbol, w.symbol) AS symbol
            , COALESCE(d.deposits_native, 0) AS deposits_native
            , COALESCE(w.withdrawals_native, 0) AS withdrawals_native
            , COALESCE(d.deposits, 0) AS deposits
            , COALESCE(w.withdrawals, 0) AS withdrawals
            , COALESCE(d.mean_deposit, 0) AS mean_deposit
            , COALESCE(w.mean_withdrawal, 0) AS mean_withdrawal
            , COALESCE(d.median_deposit, 0) AS median_deposit
            , COALESCE(w.median_withdrawal, 0) AS median_withdrawal
            , COALESCE(d.mints_native, 0) AS mints_native
            , COALESCE(w.redemptions_native, 0) AS redemptions_native
            , COALESCE(d.mints, 0) AS mints
            , COALESCE(w.redemptions, 0) AS redemptions
        FROM deposits_by_day d
        FULL JOIN withdrawals_by_day w ON d.date = w.date AND d.symbol = w.symbol
    )
    , date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (
            SELECT MIN(DATE(block_timestamp)) FROM (
                SELECT block_timestamp FROM mint_transfers
                UNION ALL
                SELECT block_timestamp FROM redeem_transfers
            )
        )
        AND date < TO_DATE(SYSDATE())
    )
    , symbols AS (
        SELECT DISTINCT symbol FROM (
            SELECT symbol FROM deposits
            UNION
            SELECT symbol FROM withdrawals
        )
    )
    , daily_net AS (
        SELECT 
            ds.date
            , s.symbol
            , COALESCE(dw.deposits_native, 0) AS deposits_native
            , COALESCE(dw.withdrawals_native, 0) AS withdrawals_native
            , COALESCE(dw.mean_deposit, 0) AS mean_deposit
            , COALESCE(dw.mean_withdrawal, 0) AS mean_withdrawal
            , COALESCE(dw.median_deposit, 0) AS median_deposit
            , COALESCE(dw.median_withdrawal, 0) AS median_withdrawal
            , COALESCE(dw.mints_native, 0) AS mints_native
            , COALESCE(dw.redemptions_native, 0) AS redemptions_native
            , COALESCE(dw.deposits, 0) AS deposits
            , COALESCE(dw.withdrawals, 0) AS withdrawals
            , COALESCE(dw.mints, 0) AS mints
            , COALESCE(dw.redemptions, 0) AS redemptions
            , COALESCE(dw.deposits_native, 0) - COALESCE(dw.withdrawals_native, 0) AS net_deposits_native
            , COALESCE(dw.deposits, 0) - COALESCE(dw.withdrawals, 0) AS net_deposits
            , COALESCE(dw.mints_native, 0) - COALESCE(dw.redemptions_native, 0) AS net_mints_native
            , COALESCE(dw.mints, 0) - COALESCE(dw.redemptions, 0) AS net_mints
        FROM date_spine ds
        CROSS JOIN symbols s
        LEFT JOIN deposits_withdrawals dw ON ds.date = dw.date AND s.symbol = dw.symbol
    )
SELECT 
    date
    , symbol AS token
    , 'ethereum' as chain
    , net_deposits_native
    , net_deposits
    , net_mints_native
    , net_mints
    , mean_deposit
    , median_deposit
    , mean_withdrawal
    , median_withdrawal
    , SUM(net_mints_native) OVER (PARTITION BY symbol ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS tvl_native
    , SUM(net_mints) OVER (PARTITION BY symbol ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS tvl
    , SUM(net_mints_native) OVER (PARTITION BY symbol ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS usde_supply_native
FROM daily_net