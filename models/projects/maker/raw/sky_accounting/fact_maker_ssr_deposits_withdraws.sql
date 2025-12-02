{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_maker_ssr_deposits_withdraws",
        unique_key=["transaction_hash", "event_index", "code"]
    )
}}

WITH ssr_deposits AS (
    SELECT 
        block_timestamp AS ts,
        transaction_hash AS hash,
        event_index,
        decoded_log:assets::number / POW(10, 18) AS ssr_flow
    FROM {{ ref('fact_ethereum_decoded_events') }}
    WHERE contract_address = lower('0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD') -- sUSDS contract
    AND event_name = 'Deposit'
    AND decoded_log:assets::number != 0
),

ssr_withdraws AS (
    SELECT 
        block_timestamp AS ts,
        transaction_hash AS hash,
        event_index,
        -decoded_log:assets::number / POW(10, 18) AS ssr_flow
    FROM {{ ref('fact_ethereum_decoded_events') }}
    WHERE contract_address = lower('0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD') -- sUSDS contract
    AND event_name = 'Withdraw'
    AND decoded_log:assets::number != 0
),

ssr_flows_combined AS (
    SELECT ts, hash, event_index, ssr_flow FROM ssr_deposits
    UNION ALL
    SELECT ts, hash, event_index, ssr_flow FROM ssr_withdraws
)

-- Increase interest-bearing USDS liability
SELECT
    ts,
    hash,
    event_index,
    21111 AS code, -- USDS (interest-bearing)
    ssr_flow AS value,
    'USDS' AS token,
    'SSR Flows' AS descriptor
FROM ssr_flows_combined

UNION ALL

-- Decrease non-interest-bearing USDS liability  
SELECT
    ts,
    hash,
    event_index,
    21121 AS code, -- USDS (non-interest bearing)
    -ssr_flow AS value,
    'USDS' AS token,
    'SSR Flows' AS descriptor
FROM ssr_flows_combined