{{
    config(
        materialized="table",
        snowflake_warehouse="BITTENSOR"
    )
}}


WITH
    tao_txns AS (
        SELECT
            date_trunc('day', timestamp) AS date,

            /* --- Deposits --- */
            SUM(CASE WHEN event_name = 'Deposit' THEN tao / 1e9 ELSE 0 END) AS amount_tao_deposited,
            COUNT(CASE WHEN event_name = 'Deposit' THEN 1 END) AS deposits,

            /* --- Withdrawals --- */
            SUM(CASE WHEN event_name = 'Withdraw' THEN tao / 1e9 ELSE 0 END) AS amount_tao_withdrawn,
            COUNT(CASE WHEN event_name = 'Withdraw' THEN 1 END) AS withdrawals,

            /* --- Transaction Fee Recycles (Active Revenue) --- */
            SUM(CASE WHEN event_name = 'TransactionFeePaid' THEN tao / 1e9 ELSE 0 END) AS txn_fee_recycled,
            COUNT(CASE WHEN event_name = 'TransactionFeePaid' THEN 1 END) AS txns

        FROM {{ source("PROD_LANDING", "raw_bittensor_events") }}
        WHERE event_name IN ('Deposit', 'Withdraw', 'TransactionFeePaid')
        GROUP BY date
)
    
SELECT
    date
    , amount_tao_deposited
    , deposits
    , amount_tao_withdrawn
    , withdrawals
    , txn_fee_recycled
    , txns
FROM tao_txns

