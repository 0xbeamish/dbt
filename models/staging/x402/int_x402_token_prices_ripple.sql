{{
    config(
        materialized="incremental",
        unique_key=["price_date"],
        incremental_strategy="merge",
        snowflake_warehouse="X402",
        cluster_by=["price_date"],
        on_schema_change="append_new_columns"
    )
}}

-- Intermediate model for XRP daily prices from CoinGecko.
--
-- Why this exists:
--   1. Match the int_x402_token_prices_<chain> pattern used by all 7
--      EVM/Solana chains, so all per-chain fact models reach prices
--      via the same indirection.
--   2. Shield fact_x402_ripple_txns from upstream CoinGecko source
--      schema changes — only this file needs to update.
--   3. Bound the price scan with an incremental window (-7d lookback),
--      so nightly runs don't scan the full DAILY_TOKEN_PRICES_BY_ID
--      table for coingecko_id='ripple'.
--
-- Schema differs from int_x402_token_prices_solana (which uses the
-- get_coingecko_prices_on_chains macro and joins on contract_address)
-- because XRPL pricing is structurally different:
--   - XRP is the native token of XRPL — no contract_address.
--   - The two IOU tokens active on XRPL (RLUSD, USDC) are $1-pegged
--     stablecoins; pricing is hardcoded in fact_x402_ripple_txns, no
--     CoinGecko lookup needed.
-- So this intermediate only carries the native XRP price series.

SELECT
    date AS price_date
    , price::FLOAT AS xrp_usd
FROM {{ source('GOLD_COINGECKO_TOKEN_PRICES', 'DAILY_TOKEN_PRICES_BY_ID') }}
WHERE coingecko_id = 'ripple'
{% if is_incremental() %}
    AND date >= (SELECT DATEADD('day', -7, MAX(price_date)) FROM {{ this }})
{% endif %}
