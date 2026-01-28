{{
    config(
        materialized="incremental",
        incremental_strategy="append",
        snowflake_warehouse="X402_MD",
        cluster_by=["transfer_date", "from_address"],
        alias="int_x402_seller_outflows_solana",
        post_hook="{% if var('backfill_start_date', none) is none %}DELETE FROM {{ this }} WHERE transfer_date < DATEADD('day', -14, CURRENT_DATE()){% endif %}"
    )
}}

/*
    Aggregated outflows FROM x402 seller addresses on Solana.

    Each row represents a unique (seller → recipient, date) pair with min/max timestamps.
    Used by int_x402_funded_pairs_solana for funding detection.

    14-day rolling window matches int_x402_relevant_transfers_solana.
    Note: Solana addresses are case-sensitive (base58), no LOWER().
*/

WITH sellers AS (
    SELECT DISTINCT seller_address AS address
    FROM {{ ref('fact_x402_solana_txns') }}
)

{% if is_incremental() %}
, existing_dates AS (
    SELECT DISTINCT transfer_date FROM {{ this }}
)
{% endif %}

SELECT
    rt.from_address,
    rt.to_address,
    rt.transfer_date,
    MIN(rt.transfer_timestamp) AS min_ts,
    MAX(rt.transfer_timestamp) AS max_ts
FROM {{ ref('int_x402_relevant_transfers_solana') }} rt
INNER JOIN sellers s ON rt.from_address = s.address
WHERE 1=1
    {% if is_incremental() and var("backfill_start_date", none) is none %}
    AND rt.transfer_date >= DATEADD('day', -1, CURRENT_DATE())
    AND rt.transfer_date < CURRENT_DATE()
    AND rt.transfer_date NOT IN (SELECT transfer_date FROM existing_dates)
    {% else %}
    {% if var("backfill_start_date", none) is not none %}
    AND rt.transfer_date >= DATEADD('day', -14, '{{ var("backfill_start_date") }}'::DATE)
    {% else %}
    AND rt.transfer_date >= DATEADD('day', -14, CURRENT_DATE())
    {% endif %}
    {% if var("backfill_end_date", none) is not none %}
    AND rt.transfer_date < DATEADD('day', 1, '{{ var("backfill_end_date") }}'::DATE)
    {% else %}
    AND rt.transfer_date < CURRENT_DATE()
    {% endif %}
    {% endif %}
GROUP BY rt.from_address, rt.to_address, rt.transfer_date
