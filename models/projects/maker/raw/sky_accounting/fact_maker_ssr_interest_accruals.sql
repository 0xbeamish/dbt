{{
    config(
        materialized="incremental",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_maker_ssr_interest_accruals",
        unique_key=["hash", "event_index", "code"],
    )
}}

WITH ssr_drip_events AS (
    SELECT 
        block_timestamp AS ts,
        transaction_hash AS hash,
        event_index,
        decoded_log
    FROM {{ ref('fact_ethereum_decoded_events') }}
    WHERE contract_address = lower('0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD') -- sUSDS contract
    AND event_name = 'Drip'
    AND (
            decoded_log:diff::number != 0
            or decoded_log:rho::number != 0 -- Have to account for cases when contract is decoded incorrectly and "diff" is labeled as "rho"
    )
    {% if is_incremental() %}
    AND block_timestamp >= (SELECT MAX(ts) FROM {{ this }})
    {% endif %}
),

ssr_expenses_aggregated AS (
    SELECT 
        ts,
        hash,
        event_index,
        SUM(COALESCE(decoded_log:diff::number, decoded_log:rho::number) / POW(10, 18)) AS value
    FROM ssr_drip_events
    GROUP BY ts, hash, event_index
)

-- SSR Expenses: Increased interest-bearing USDS liability
SELECT
    ts,
    hash,
    event_index,
    21111 AS code, -- USDS (interest bearing)
    value AS value,
    'USDS' as token,
    'SSR Expenses' as descriptor,
    cast(null as varchar) as ilk
FROM ssr_expenses_aggregated

UNION ALL

-- SSR Expenses: Decreased equity (expense recognition)
SELECT
    ts,
    hash,
    event_index,
    31611 AS code, -- Circulating USDS (direct expenses)
    -value AS value,
    'USDS' as token,
    'SSR Flows' as descriptor,
    cast(null as varchar) as ilk
FROM ssr_expenses_aggregated
