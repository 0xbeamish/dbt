{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date"],
        snowflake_warehouse="BITTENSOR"
    )
}}


{% set backfill_date = var("backfill_date", None) %}

WITH
    filtered_events AS (
        SELECT
            timestamp,
            event_name,
            tao_numeric
        FROM {{ ref('fact_bittensor_all_events') }}
        WHERE event_name IN ('Deposit', 'Withdraw', 'TransactionFeePaid')
            AND timestamp >= '2023-03-20'
        {% if backfill_date %}
            AND date(timestamp) >= to_date('{{ backfill_date }}')
        {% elif is_incremental() %}
            AND date(timestamp) >= dateadd('day', -3, (SELECT max(date) FROM {{ this }}))
        {% endif %}
    )
    , tao_txns AS (
        SELECT
            date_trunc('day', timestamp) AS date,

            /* --- Deposits --- */
            SUM(CASE WHEN event_name = 'Deposit' THEN tao_numeric / 1e9 ELSE 0 END) AS amount_tao_deposited,
            COUNT(CASE WHEN event_name = 'Deposit' THEN 1 END) AS deposits,

            /* --- Withdrawals --- */
            SUM(CASE WHEN event_name = 'Withdraw' THEN tao_numeric / 1e9 ELSE 0 END) AS amount_tao_withdrawn,
            COUNT(CASE WHEN event_name = 'Withdraw' THEN 1 END) AS withdrawals,

            /* --- Transaction Fee Recycles (Active Revenue) --- */
            SUM(CASE WHEN event_name = 'TransactionFeePaid' THEN tao_numeric / 1e9 ELSE 0 END) AS txn_fee_recycled,
            COUNT(CASE WHEN event_name = 'TransactionFeePaid' THEN 1 END) AS txns

        FROM filtered_events
        GROUP BY date
    )
    , date_spine AS (
        {{ custom_date_spine(ctes_list=['tao_txns']) }}
    )

SELECT
    date_spine.date
    , amount_tao_deposited
    , deposits
    , amount_tao_withdrawn
    , withdrawals
    , txn_fee_recycled
    , txns
FROM date_spine
LEFT JOIN tao_txns
    ON date_spine.date = tao_txns.date
