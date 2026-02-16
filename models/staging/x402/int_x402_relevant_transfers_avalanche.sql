{{
    config(
        materialized="incremental",
        incremental_strategy="append",
        snowflake_warehouse="X402_MD",
        cluster_by=["transfer_date", "from_address", "to_address"],
        alias="int_x402_relevant_transfers_avalanche",
        post_hook="{% if var('backfill_start_date', none) is none %}DELETE FROM {{ this }} WHERE transfer_date < DATEADD('day', -14, CURRENT_DATE()){% endif %}"
    )
}}

/*
    Avalanche token transfers involving x402 participant addresses.

    Materialized separately per chain to avoid CTE memory issues when joining.
    Each chain's transfers are in their own table for efficient direct access.
*/

{% set lookback_days = 14 %}

WITH x402_addresses AS (
    SELECT address FROM {{ ref('int_x402_addresses') }} WHERE chain = 'avalanche'
)

{% if is_incremental() %}
, existing_dates AS (
    SELECT DISTINCT transfer_date FROM {{ this }}
)
{% endif %}

SELECT
    LOWER(tt.from_address) AS from_address,
    LOWER(tt.to_address) AS to_address,
    tt.block_timestamp::DATE AS transfer_date,
    tt.block_timestamp AS transfer_timestamp
FROM {{ source('AVALANCHE_FLIPSIDE', 'ez_token_transfers') }} tt
WHERE tt.contract_address IS NOT NULL
    AND tt.raw_amount > 0
    {% if is_incremental() and var("backfill_start_date", none) is none %}
    AND tt.block_timestamp >= DATEADD('day', -1, CURRENT_DATE())
    AND tt.block_timestamp < CURRENT_DATE()
    AND tt.block_timestamp::DATE NOT IN (SELECT transfer_date FROM existing_dates)
    {% else %}
    {% if var("backfill_start_date", none) is not none %}
    AND tt.block_timestamp >= '{{ var("backfill_start_date") }}'::DATE
    {% else %}
    AND tt.block_timestamp >= DATEADD('day', -{{ lookback_days }}, CURRENT_DATE())
    {% endif %}
    {% if var("backfill_end_date", none) is not none %}
    AND tt.block_timestamp < DATEADD('day', 1, '{{ var("backfill_end_date") }}'::DATE)
    {% else %}
    AND tt.block_timestamp < CURRENT_DATE()
    {% endif %}
    {% endif %}
    AND (
        LOWER(tt.from_address) IN (SELECT address FROM x402_addresses)
        OR LOWER(tt.to_address) IN (SELECT address FROM x402_addresses)
    )
