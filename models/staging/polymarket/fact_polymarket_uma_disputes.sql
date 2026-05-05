{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key="date",
        incremental_strategy="delete+insert"
    )
}}

WITH dispute_events AS (
    SELECT
        DATE(block_timestamp) AS date,
        decoded_log:disputer::VARCHAR AS disputer
    FROM {{ ref("fact_polygon_decoded_events") }}
    WHERE event_name = 'DisputePrice'
      AND decoded_log_status = TRUE
      AND LOWER(decoded_log:requester::VARCHAR) IN (
          '0xcb1822859cef82cd2eb4e6276c7916e692995130', -- legacy Polymarket UMA resolution module (v0)
          '0x6a9d222616c90fca5754cd1333cfd9b7fb6a4f74', -- UmaCtfAdapter (binary CTF markets)
          '0x2f5e3684cb1f318ec51b00edba38d79ac2c0aa9d', -- NegRiskUmaCtfAdapter (neg-risk / multi-outcome markets)
          '0x4bfb41d5b3570defd03c39a9a4d8de6bd8b8982e'  -- CTF Exchange v1 (included for parity with Dune query 4409767)
      )
      AND block_timestamp >= '2024-01-01'
    {% if is_incremental() %}
      -- Lookback anchored to current_date(), not MAX(date) FROM {{ this }}.
      -- Disputes are sparse: if we anchored to MAX(date), the lookback would
      -- silently grow unbounded across dispute-free stretches, scanning ever
      -- more upstream data each run. 7 days covers any reasonable run gap.
      AND block_timestamp >= DATEADD('day', -7, current_date())
    {% endif %}
)

SELECT
    date,
    COUNT(*) AS uma_disputes_count,
    COUNT(DISTINCT disputer) AS uma_unique_disputers
FROM dispute_events
GROUP BY 1
