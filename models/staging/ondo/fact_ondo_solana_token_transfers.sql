{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index"],
        on_schema_change="append_new_columns",
        snowflake_warehouse="ONDO",
        cluster_by=["mint", "block_date"],
    )
}}

-- Solana SPL transfers, pre-filtered to the Ondo GM token universe.
-- Source: SOLANA_FLIPSIDE.CORE.FACT_TRANSFERS — the only existing well-pruned
-- token table on Solana that contains non-stablecoin contract addresses.
-- BRONZE.SOLANA.FACT_STABLECOIN_TOKEN_TRANSFERS is clustered on
-- (contract_address, block_date) but scopes only to stablecoin contracts;
-- the equivalent RWA-universe table does not exist yet.
--
-- This is the cheap pre-filter step so downstream models (balances,
-- holders, mints/burns) can run sub-second instead of full-scanning the
-- huge fact_solana_address_balances_by_token table (clustered on
-- address_prefix, no block_timestamp pruning).

SELECT
    t.block_timestamp
    , t.block_timestamp::DATE        AS block_date
    , t.block_id                     AS block_number
    , t.tx_id                        AS tx_hash
    , t.index
    , t.mint
    , t.tx_from                      AS from_address
    , t.tx_to                        AS to_address
    , t.amount
FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} t
INNER JOIN {{ ref('dim_ondo_token_addresses') }} ta
    ON t.mint = ta.token_address              -- case-sensitive on Solana
WHERE ta.chain = 'solana'
{% if is_incremental() %}
    AND t.block_timestamp >= (
        SELECT DATEADD('day', -3, MAX(block_timestamp)) FROM {{ this }}
    )
{% endif %}
