{{
    config(
        materialized="table",
        snowflake_warehouse="MORPHO",
    )
}}

-- WORKAROUND: Uses seed file instead of Flipside because older CreateMarket events weren't decoded
-- Seed contains manually decoded market metadata verified from Optimism block explorer
-- Contract: https://optimistic.etherscan.io/address/0xce95AfbB8EA029495c66020883F87aaE8864AF92
--
-- Why seed file instead of macro:
--   Flipside's Optimism decoded logs are missing CreateMarket events before Oct 2025.
--   The raw logs exist but weren't decoded. Other Morpho chains (Ethereum, Base) use the
--   morpho_event_CreateMarket macro which queries decoded logs - that doesn't work here.
--
-- Why materialized='table' instead of 'incremental':
--   Seeds are static CSV data. Using 'table' is more honest than 'incremental' with no WHERE clause.
--   The seed only has 6 rows, so full rebuild is trivial (<1ms).
--
-- Maintenance:
--   To add new markets: update seeds/morpho_optimism_markets_seed.csv and run:
--   `dbt seed -s morpho_optimism_markets_seed && dbt run -s fact_morpho_optimism_event_CreateMarket`
--
-- event_index assumption:
--   Verified via block explorer that each CreateMarket tx has only one event, so event_index=0.
--   All 6 market transaction hashes were checked manually. Uniqueness of transaction_hash
--   is enforced by seed schema test, guaranteeing uniqueness of (transaction_hash, event_index).
--
-- TODO: Switch to morpho_event_CreateMarket macro when Flipside fixes Optimism decoding
SELECT
    block_timestamp::timestamp as block_timestamp,
    transaction_hash,
    0 as event_index,
    market_id,
    collateral_token,
    loan_token,
    oracle_address,
    irm_address,
    lltv_raw::number(38,0) as lltv_raw,
    (lltv_raw::number(38,0) / POW(10, 18)) as lltv_percentage
FROM {{ ref('morpho_optimism_markets_seed') }}
