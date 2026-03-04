-- MiniPay Registered Addresses
--
-- One row per MiniPay wallet address with its earliest registration timestamp.
-- MiniPay is a mobile wallet on Celo; this table tracks every wallet that has
-- called the registration function on the MiniPay factory contract.
--
-- Consumed by Tether via the Databricks Iceberg share (tether.minipay_registered_addresses).
--
-- unique_key is "account" (not composite) so that dbt MERGE matches on account
-- rather than inserting a duplicate when an account re-registers within the
-- 7-day incremental window. merge_exclude_columns protects first_tx from being
-- overwritten by the windowed MIN — preserving the true historical minimum.
--
-- History:
--   2025-03 — Created (original unique_key was ["account", "first_tx"])
--   2026-02 — Fixed unique_key to "account" to eliminate duplicates (dbt#3172)
--             Switched from source() to ref() for lineage visibility

{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        snowflake_warehouse="STANDARD_8D737A18",
        unique_key="account",
        merge_exclude_columns=["first_tx"],
        group="tether",
    )
}}

SELECT
    -- Wallet address: bytes 82-101 of the trace input (hex-encoded, 0-indexed),
    -- which is characters 163-202 of the input string (after the 0x prefix and
    -- 4-byte function selector + 64-byte padded first arg)
    lower('0x' || substr(input, 163, 40)) AS account
    , min(block_timestamp) AS first_tx
FROM
    {{ ref('fact_celo_traces') }}
WHERE
    -- MiniPay factory contract
    lower(from_address) = '0xc245ed03ed53cf862a274a76dcd94549ce1e0401'
    -- registerAccount() function selector
    AND substr(input, 1, 10) = '0xb71aae46'
    -- Only successful traces
    AND status = 1
    {% if is_incremental() %}
    -- 7-day lookback from the most recent registration in the table.
    -- Re-registrations within this window match on account; merge_exclude_columns
    -- prevents overwriting first_tx with the windowed MIN.
        AND block_timestamp
        >= (SELECT dateadd('day', -7, max(first_tx)) FROM {{ this }})
    {% endif %}
GROUP BY
    1
