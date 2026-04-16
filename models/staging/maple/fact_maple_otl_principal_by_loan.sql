{{
    config(
        materialized='incremental',
        unique_key=['tx_hash', 'event_index'],
        incremental_strategy='merge',
        snowflake_warehouse='MAPLE',
    )
}}

{# Tracks per-loan principal for Open Term Loans by joining
   PrincipalOutUpdated events with co-occurring events that
   reference the individual loan address (loan_).

   Incremental: uses the already-materialized upstream for principal events,
   and only scans Flipside decoded logs for NEW tx_hashes (loan refs). #}

WITH otl_managers AS (
    SELECT DISTINCT LOWER(open_term_loan_manager) AS manager_address
    FROM {{ source('MANUAL_STATIC_TABLES', 'maple_contract_addresses') }}
    WHERE open_term_loan_manager IS NOT NULL
),

{# Read the full upstream principal-events table (small, already materialized).
   We need all rows so LAG can produce the correct previous value for new events. #}
all_principal_events AS (
    SELECT
        block_timestamp,
        tx_hash,
        event_index,
        block AS block,
        LOWER(contract_address) AS contract_address,
        principalOut_
    FROM {{ ref('fact_maple_v2_OpenTermLoanManager_PrincipalOutUpdated') }}
),

{# The subset we're actually inserting/updating this run. #}
new_principal_events AS (
    SELECT * FROM all_principal_events
    {% if is_incremental() %}
    WHERE block_timestamp > (SELECT DATEADD('day', -1, MAX(block_timestamp)) FROM {{ this }})
    {% endif %}
),

{# Expensive scan: only look up loan_ references for the NEW tx_hashes.
   event_name filter enables Flipside's partition pruning. #}
loan_references AS (
    SELECT DISTINCT
        tx_hash,
        LOWER(contract_address) AS contract_address,
        decoded_log:loan_::string AS loan_address
    FROM {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
    WHERE event_name IN ('PaymentAdded', 'PaymentRemoved', 'ClaimedFundsDistributed')
      AND LOWER(contract_address) IN (SELECT manager_address FROM otl_managers)
      AND tx_hash IN (SELECT tx_hash FROM new_principal_events)
),

{# Compute LAG over the full event history so deltas are always correct. #}
with_lag AS (
    SELECT
        *,
        LAG(principalOut_) OVER (
            PARTITION BY contract_address ORDER BY block, event_index
        ) AS prev_principal_out_raw
    FROM all_principal_events
)

SELECT
    DATE(wl.block_timestamp) AS date,
    wl.block_timestamp,
    wl.tx_hash,
    wl.event_index,
    wl.block,
    wl.contract_address AS manager_address,
    lr.loan_address,
    ca.pool_name,
    ca.asset,
    wl.principalOut_ / POWER(10, ca.decimals) AS pool_principal_out,
    (wl.principalOut_ - COALESCE(wl.prev_principal_out_raw, 0)) / POWER(10, ca.decimals) AS delta
FROM with_lag wl
LEFT JOIN loan_references lr
    ON wl.tx_hash = lr.tx_hash AND wl.contract_address = lr.contract_address
LEFT JOIN {{ source('MANUAL_STATIC_TABLES', 'maple_contract_addresses') }} ca
    ON wl.contract_address = LOWER(ca.open_term_loan_manager)
WHERE ca.pool_name IS NOT NULL
  AND wl.tx_hash IN (SELECT tx_hash FROM new_principal_events)
