{{ config(
    materialized = "incremental",
    unique_key = ["transaction_id", "program_id", "transition_id"],
    tags = ["bridge"]
) }}

{% set max_ts = get_max_timestamp(this, 'block_timestamp') %}

-- Aleo encodes primitive type as a value-suffix in INPUT.value:
--   * u128 amounts:   "1000000u128"      → identified by ENDS_WITH(value, 'u128')
--   * aleo addresses: "aleo1<bech32m>"   → identified by STARTS_WITH(value, 'aleo1')
-- INPUT has no separate "type" column distinguishing canonical amount vs.
-- address vs. record fields, so we filter on the value's encoded suffix/prefix.
-- For mint_public / burn_public on the stablecoin bridges, each transition has
-- exactly one u128 amount input and one aleo1 address input (verified empirically
-- across 441 transitions, 2024-2026; max counts are 1).

SELECT
    t.block_number AS block_height
    , t.block_timestamp
    , t.transaction_id
    , t.id AS transition_id
    , t.program AS program_id
    , t.function AS function_name
    , addr.value AS address
    -- SAFE_CAST returns NULL on parse failure rather than crashing the job.
    -- Defensive against malformed on-chain values that match ENDS_WITH('u128')
    -- but contain non-numeric content before the suffix.
    , SAFE_CAST(REGEXP_REPLACE(amount.value, r'u128$', '') AS NUMERIC) / 1000000 AS amount_usd
    , CASE
        WHEN t.function = 'mint_public' THEN 'INBOUND'
        WHEN t.function = 'burn_public' THEN 'OUTBOUND'
      END AS direction
FROM {{ source("ALEO_BIGQUERY", "TRANSITION") }} t
INNER JOIN {{ source("ALEO_BIGQUERY", "INPUT") }} amount
    ON amount.transition_id = t.id
    AND ENDS_WITH(amount.value, 'u128')
LEFT JOIN {{ source("ALEO_BIGQUERY", "INPUT") }} addr
    ON addr.transition_id = t.id
    AND STARTS_WITH(addr.value, 'aleo1')
WHERE t.status = 'accepted'
    AND t.program IN ('usdcx_stablecoin.aleo', 'usad_stablecoin.aleo')
    AND t.function IN ('mint_public', 'burn_public')
    {% if is_incremental() %}
        AND t.block_timestamp > TIMESTAMP('{{ max_ts }}')
    {% endif %}
