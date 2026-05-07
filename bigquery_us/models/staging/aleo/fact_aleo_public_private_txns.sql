{{ config(
    materialized = "incremental",
    unique_key = "date"
) }}

{% set max_date = get_max_timestamp(this, 'date') %}

WITH
    -- A transaction is private iff ANY of its accepted transitions consumed at
    -- least one INPUT.type='record' (i.e. spent shielded UTXO state). Aleo's
    -- authoritative definition; supersedes prior INPUT.type='private' heuristic.
    -- transition_inputs already groups to one row per (date, transaction_id),
    -- so the previous separate tx_classification CTE was a no-op re-group; folded in.
    tx_per_day AS (
        SELECT
            DATE(t.block_timestamp) AS date,
            t.transaction_id,
            MAX(CASE WHEN i.type = 'record' THEN 1 ELSE 0 END) AS is_private
        FROM {{ source("ALEO_BIGQUERY", "TRANSITION") }} t
        LEFT JOIN {{ source("ALEO_BIGQUERY", "INPUT") }} i
            ON i.transition_id = t.id
        WHERE t.status = 'accepted'
            {% if is_incremental() %}
                AND DATE(t.block_timestamp) > DATE('{{ max_date }}')
            {% endif %}
        GROUP BY 1, 2
    )
    , tx_counts AS (
        SELECT
            date,
            COUNT(DISTINCT IF(is_private = 1, transaction_id, NULL)) AS private_txns,
            COUNT(DISTINCT IF(is_private = 0, transaction_id, NULL)) AS public_txns
        FROM tx_per_day
        GROUP BY 1
    )

    -- Private credits.aleo transfer volume — independent of the public/private
    -- classification above. Counts native AKT volume in transfer_* functions on
    -- the credits.aleo program. Filters t.status='accepted' so failed/rejected
    -- transitions don't inflate the volume.
    , private_credits_transitions AS (
        SELECT
            DATE(t.block_timestamp) AS date,
            t.transaction_id,
            t.id AS transition_id
        FROM {{ source("ALEO_BIGQUERY", "TRANSITION") }} t
        WHERE t.status = 'accepted'
            AND t.function IN ('transfer_public_to_private', 'transfer_private_to_public', 'transfer_private')
            AND LOWER(t.program) = 'credits.aleo'
            {% if is_incremental() %}
                AND DATE(t.block_timestamp) > DATE('{{ max_date }}')
            {% endif %}
    )
    , private_txn_volume AS (
        -- Aleo's u64 transfer-amount inputs encode as "<amount>u64". Strip the
        -- suffix, parse as FLOAT64, divide by 1e6 (credits.aleo uses 6 decimals).
        -- ENDS_WITH(i.value, 'u64') filters to the canonical amount inputs
        -- (other input types like records, addresses, structs don't carry the u64 suffix).
        -- Aleo IDs are deterministically lowercase (bech32m / hex), so direct
        -- column equality lets BigQuery use clustering + column statistics.
        -- LOWER() on both sides was a defensive no-op carried from the
        -- previous model and prevented those optimizations.
        SELECT
            p.date,
            SUM(SAFE_CAST(REGEXP_REPLACE(i.value, r'u64$', '') AS FLOAT64) / 1e6) AS private_transfer_volume_native
        FROM private_credits_transitions p
        JOIN {{ source("ALEO_BIGQUERY", "INPUT") }} i
            ON p.transaction_id = i.transaction_id
            AND p.transition_id = i.transition_id
        WHERE ENDS_WITH(i.value, 'u64')
        GROUP BY 1
    )
SELECT
    c.date,
    c.public_txns,
    c.private_txns,
    v.private_transfer_volume_native
FROM tx_counts c
LEFT JOIN private_txn_volume v USING (date)
