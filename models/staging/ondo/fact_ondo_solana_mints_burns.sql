{{
    config(
        materialized="incremental",
        unique_key=["date", "chain", "token"],
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
        snowflake_warehouse="ONDO",
    )
}}

-- Solana mints and burns for the Ondo GM token universe.
-- Solana SPL mint/burn events live in dedicated action tables
-- (FACT_TOKEN_MINT_ACTIONS, FACT_TOKEN_BURN_ACTIONS), not as wallet-to-zero
-- transfers like EVM. Native amounts = raw_amount / 10^decimal.
--
-- Cumulative net_shares_tokenized is computed downstream in
-- fact_ondo_mints_burns (across all chains) — recomputing it here under an
-- incremental window would silently break the cumulative semantics, so we
-- emit only the per-day deltas and let the downstream handle aggregation.
--
-- T-% FILTER PLACEMENT: this model does NOT filter t_prefixed tokens.
-- The EVM branches in fact_ondo_mints_burns filter via `NOT ta.t_prefixed`
-- at their dim join; the Solana branch of that same parent UNION applies
-- `WHERE UPPER(token) NOT LIKE 'T-%'` to this feed. Same outcome via the
-- consumer-side pattern. If you add a non-Ondo-stocks Solana mint to the
-- dim with a T- prefix in the future, the parent's filter still catches it.

WITH
    mints AS (
        SELECT
            DATE(m.block_timestamp) AS date
            , 'solana' AS chain
            , ta.token
            , SUM(m.mint_amount / POW(10, m.decimal)) AS mints_native
            , 0 AS burns_native
        FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_mint_actions') }} m
        INNER JOIN {{ ref("dim_ondo_token_addresses") }} ta
            ON m.mint = ta.token_address                       -- case-sensitive
        WHERE ta.chain = 'solana'
        {% if is_incremental() %}
            AND DATE(m.block_timestamp) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
        GROUP BY 1, 2, 3
    )

    , burns AS (
        SELECT
            DATE(b.block_timestamp) AS date
            , 'solana' AS chain
            , ta.token
            , 0 AS mints_native
            , SUM(b.burn_amount / POW(10, b.decimal)) AS burns_native
        FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_token_burn_actions') }} b
        INNER JOIN {{ ref("dim_ondo_token_addresses") }} ta
            ON b.mint = ta.token_address
        WHERE ta.chain = 'solana'
        {% if is_incremental() %}
            AND DATE(b.block_timestamp) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
        {% endif %}
        GROUP BY 1, 2, 3
    )

SELECT
    date
    , chain
    , token
    , SUM(mints_native) AS mints_native
    , SUM(burns_native) AS burns_native
    , SUM(mints_native) - SUM(burns_native) AS net_supply_change_native
FROM (
    SELECT * FROM mints
    UNION ALL
    SELECT * FROM burns
)
GROUP BY 1, 2, 3
