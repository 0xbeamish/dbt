{{config(materialized="table", snowflake_warehouse="ETHENA")}}

WITH
    usdtb_mints AS (
        SELECT
            block_timestamp
            , tx_hash
            , symbol
            , amount AS mints_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
        WHERE 1=1
            AND LOWER(from_address) = LOWER('0x0000000000000000000000000000000000000000')
            AND LOWER(contract_address) = LOWER('0xc139190f447e929f090edeb554d95abb8b18ac1c')
    )
    , deposits_mints AS (
        SELECT
            DATE(ez.block_timestamp) AS date
            , ez.symbol AS deposit_token
            , COUNT(DISTINCT ez.from_address) AS usdtb_dau
            , COUNT(DISTINCT ez.tx_hash) AS usdtb_txns
            , SUM(ez.amount) AS deposits_native
            , SUM(CASE WHEN ez.symbol = 'BUIDL' THEN ez.amount ELSE ez.amount_usd END) AS deposits_usd
            , AVG(CASE WHEN ez.symbol = 'BUIDL' THEN ez.amount ELSE ez.amount_usd END) AS mean_deposit
            , MEDIAN(CASE WHEN ez.symbol = 'BUIDL' THEN ez.amount ELSE ez.amount_usd END) AS median_deposit
            , SUM(m.mints_native) AS mints_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }} ez
        JOIN usdtb_mints m USING (tx_hash, block_timestamp)            
        WHERE LOWER(ez.to_address) = LOWER('0xa38ee4a24886fee6f696c65a7b26ce5f42f73f68') -- Ethena: Coinbase Pallas Custody
            AND LOWER(ez.from_address) <> '0x0000000000000000000000000000000000000000' -- Don't count mints to the 0xa38 contract as a deposit
        GROUP BY 1,2
    )
    , usdtb_burns AS (
        SELECT
            block_timestamp
            , tx_hash
            , symbol
            , amount AS burns_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
        WHERE LOWER(to_address) = LOWER('0x0000000000000000000000000000000000000000')
            AND LOWER(contract_address) = LOWER('0xc139190f447e929f090edeb554d95abb8b18ac1c')
    )
    , withdrawals_burns AS (
        SELECT
            DATE(ez.block_timestamp) AS date
            , ez.symbol AS withdrawal_token
            , COUNT(DISTINCT ez.tx_hash) AS usdtb_txns
            , SUM(ez.amount) AS withdrawals_native
            , SUM(CASE WHEN ez.symbol = 'BUIDL' THEN ez.amount ELSE ez.amount_usd END) AS withdrawals_usd
            , AVG(CASE WHEN ez.symbol = 'BUIDL' THEN ez.amount ELSE ez.amount_usd END) AS mean_withdrawal
            , MEDIAN(CASE WHEN ez.symbol = 'BUIDL' THEN ez.amount ELSE ez.amount_usd END) AS median_withdrawal
            , SUM(b.burns_native) AS burns_native
        FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }} ez
        JOIN usdtb_burns b USING (tx_hash, block_timestamp)
        WHERE LOWER(ez.from_address) = LOWER('0xa3ddbf92077b850e29c4805df0a2459ae048416a')
            AND LOWER(ez.to_address) <> LOWER('0x0000000000000000000000000000000000000000') -- Don't count burns from the 0xa3d contract as a withdrawal
        GROUP BY 1,2
    )
    , net_daily AS (
        SELECT
            COALESCE(d.date, w.date) AS date
            , COALESCE(d.deposit_token, w.withdrawal_token) AS token
            , d.usdtb_dau
            , d.usdtb_txns + w.usdtb_txns AS usdtb_txns
            , d.deposits_native
            , w.withdrawals_native
            , COALESCE(d.deposits_native, 0) - COALESCE(w.withdrawals_native, 0) AS net_deposits_native
            , d.deposits_usd
            , w.withdrawals_usd
            , COALESCE(d.deposits_usd, 0) - COALESCE(w.withdrawals_usd, 0) AS net_deposits
            , COALESCE(d.mean_deposit, 0) AS mean_deposit
            , COALESCE(w.mean_withdrawal, 0) AS mean_withdrawal
            , COALESCE(d.median_deposit, 0) AS median_deposit
            , COALESCE(w.median_withdrawal, 0) AS median_withdrawal
            , d.mints_native
            , w.burns_native
            , COALESCE(d.mints_native, 0) - COALESCE(w.burns_native, 0) AS net_mints_native
        FROM deposits_mints d
        FULL OUTER JOIN withdrawals_burns w ON d.date = w.date AND d.deposit_token = w.withdrawal_token
    )
    , tvl_series AS (
        SELECT
            date
            , token
            , net_deposits_native
            , net_deposits
            , mean_deposit
            , mean_withdrawal
            , median_deposit
            , median_withdrawal
            , net_mints_native
            , usdtb_txns
            , usdtb_dau
            , SUM(net_deposits_native) OVER (PARTITION BY token ORDER BY date) AS tvl_native
            , SUM(net_deposits) OVER (PARTITION BY token ORDER BY date) AS tvl
            , SUM(net_mints_native) OVER (PARTITION BY token ORDER BY date) AS usdtb_supply_native
        FROM net_daily
    )
    , date_token_spine AS (
        SELECT 
            ds.date
            , t.token
        FROM {{ ref("dim_date_spine") }} ds
        CROSS JOIN (SELECT DISTINCT token FROM tvl_series) t
        WHERE date > (SELECT MIN(date) FROM tvl_series)
            AND date < TO_DATE(SYSDATE())
    )
SELECT
    dts.date
    , dts.token
    , t.usdtb_txns
    , t.usdtb_dau
    , t.net_deposits_native
    , t.net_deposits
    , t.net_mints_native
    , t.mean_deposit
    , t.mean_withdrawal
    , t.median_deposit
    , t.median_withdrawal
    , LAST_VALUE(t.tvl IGNORE NULLS) OVER (PARTITION BY dts.token ORDER BY dts.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS tvl
    , LAST_VALUE(t.tvl_native IGNORE NULLS) OVER (PARTITION BY dts.token ORDER BY dts.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS tvl_native
    , LAST_VALUE(t.usdtb_supply_native IGNORE NULLS) OVER (PARTITION BY dts.token ORDER BY dts.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS usdtb_supply_native
FROM date_token_spine dts
LEFT JOIN tvl_series t USING (date, token)
ORDER BY date DESC