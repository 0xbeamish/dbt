{# --------------------------------------------------------------------------
   dexs_quote_assets.sql
   ---------------------------------------------------------------------------
   Aggregates DEX swap volume by (date, chain, exchange, quote_asset) across
   5 chains and 7 data sources. Used in the Tether delivery suite to provide
   USDT market-share context on decentralized exchanges.

   Upstream sources:
     - Flipside ez_dex_swaps (Base, Ethereum, Arbitrum, BSC, Solana)
         Pre-enriched DEX swap data with token symbols and USD pricing.
         EVM columns: symbol_in, symbol_out, amount_in_usd, amount_out_usd
         Solana columns: swap_from_symbol, swap_to_symbol, swap_from_amount_usd, swap_to_amount_usd
         NOTE: Flipside leaves USD amounts NULL when it lacks a price for the
         token (common for memecoins, new tokens, obscure LPs). NULL rates
         range from ~38% (Ethereum) to ~66% (Solana) per side.
     - fact_pumpswap_trades (ref)
         Artemis-built Solana Pumpswap DEX trades. Same column pattern as
         Solana Flipside but with decoded on-chain data + Flipside hourly prices.
     - fact_pumpfun_trades_full_history (ref)
         Artemis-built Solana Pump.fun bonding-curve trades (legacy + decoded).

   Downstream consumers:
     - Terminal table — consumed directly via Snowflake by the Tether data
       team and Bloomberg integration. No downstream dbt refs.
   -------------------------------------------------------------------------- #}

{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        snowflake_warehouse="STANDARD_8D737A18",
        unique_key=["date_day", "chain_name", "chain_id", "exchange_name", "quote_asset"]
    )
}}

{# ---------------------------------------------------------------------------
   Quote Asset Classification
   ---------------------------------------------------------------------------
   Classifies the "from" token into a quote-asset bucket. Priority order:
     1. USDT — checked on BOTH sides (symbol_in AND symbol_out) to separate
        "USDT is the quote" vs "what quote assets are used to buy/sell USDT"
     2. USDC
     3. BTC variants (WBTC, BTC, cbBTC)
     4. ETH variants (WETH, ETH)
     5. SOL variants (SOL, WSOL, and major liquid staking tokens)
     6. Other stablecoins (curated list of smaller USD-pegged assets)
     7. Everything else → 'Other crypto'

   NOTE: Classification is direction-dependent — only inspects the "from"
   symbol (except USDT). A swap ETH→USDC = "WETH", but USDC→ETH = "USDC".
   See enhancement plan for bidirectional classification discussion.
   -------------------------------------------------------------------------- #}

{# ---------------------------------------------------------------------------
   Outlier Filter — |log10(amount_in_usd) - log10(amount_out_usd)| < 2
   ---------------------------------------------------------------------------
   Rejects swaps where the two USD sides differ by more than 100x (2 orders
   of magnitude). This removes trades with stale/missing Flipside price data
   where one side is wildly mispriced (e.g. $0.01 in vs $50,000 out).

   NULL-guard: Flipside leaves USD amounts NULL when it has no price for a
   token — this is common across ALL chains (38-66% of swaps have at least
   one NULL side). The filter is only applied when BOTH USD amounts are
   present; single-sided-price swaps pass through untouched since the log
   ratio is meaningless with a missing side.

   Edge cases within the log formula:
     - NULLIF(x, 0): prevents log(0) which is undefined
     - COALESCE(..., 1): maps zero → log10(1) = 0
     - ABS() on inner values: guards against negative USD amounts
   -------------------------------------------------------------------------- #}

{# ---------------------------------------------------------------------------
   Incremental Strategy — 3-day lookback
   ---------------------------------------------------------------------------
   On incremental runs: block_timestamp >= max(date_day) - 3 days.
   The 3-day overlap handles late-arriving Flipside data (prices and newly
   decoded swaps can backfill up to ~48h after the block timestamp).
   -------------------------------------------------------------------------- #}

WITH all_dex AS (

    {# ── Base (Flipside) ───────────────────────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'base' AS chain,
        platform AS dex,
        CASE
            WHEN symbol_in = 'USDT' THEN 'USDT'
            WHEN symbol_out = 'USDT' THEN 'Quote assets for USDT'
            WHEN symbol_in = 'USDC' THEN 'USDC'
            WHEN symbol_in IN ('WBTC', 'BTC', 'cbBTC') THEN 'WBTC'
            WHEN symbol_in IN ('WETH', 'ETH') THEN 'WETH'
            WHEN symbol_in IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') THEN 'SOL'
            WHEN symbol_in IN ('XAUt', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') THEN 'Gold'
            WHEN symbol_in IN ('USDe', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'sUSD', 'USDY') THEN 'Other stablecoins'
            ELSE 'Other crypto'
        END AS quote_asset,
        SUM(COALESCE(amount_out_usd, amount_in_usd)) AS volume,
        COUNT(DISTINCT tx_hash) AS trades
    FROM {{ source('BASE_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    WHERE
        {# Exclude known high-volume MEV bot on Base #}
        origin_from_address NOT IN ('0xf14149bde6f7e2573f38aceda6220d7dfff66592')
        {# Outlier filter: only when both USD sides are present (NULL = no Flipside price) #}
        AND (
            amount_in_usd IS NULL
            OR amount_out_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(amount_in_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(amount_out_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4
    {# Drops groups where all swaps are unpriced (both USD sides NULL); these contribute no useful volume #}
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── Ethereum (Flipside) ───────────────────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'ethereum' AS chain,
        platform AS dex,
        CASE
            WHEN symbol_in = 'USDT' THEN 'USDT'
            WHEN symbol_out = 'USDT' THEN 'Quote assets for USDT'
            WHEN symbol_in = 'USDC' THEN 'USDC'
            WHEN symbol_in IN ('WBTC', 'BTC', 'cbBTC') THEN 'WBTC'
            WHEN symbol_in IN ('WETH', 'ETH') THEN 'WETH'
            WHEN symbol_in IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') THEN 'SOL'
            WHEN symbol_in IN ('XAUt', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') THEN 'Gold'
            WHEN symbol_in IN ('USDe', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'sUSD', 'USDY') THEN 'Other stablecoins'
            ELSE 'Other crypto'
        END AS quote_asset,
        SUM(COALESCE(amount_out_usd, amount_in_usd)) AS volume,
        COUNT(DISTINCT tx_hash) AS trades
    FROM {{ source('ETHEREUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    WHERE
        {# Outlier filter: only when both USD sides are present #}
        (
            amount_in_usd IS NULL
            OR amount_out_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(amount_in_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(amount_out_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4
    {# Drops groups where all swaps are unpriced (both USD sides NULL); these contribute no useful volume #}
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── Arbitrum (Flipside) ───────────────────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'arbitrum' AS chain,
        platform AS dex,
        CASE
            WHEN symbol_in = 'USDT' THEN 'USDT'
            WHEN symbol_out = 'USDT' THEN 'Quote assets for USDT'
            WHEN symbol_in = 'USDC' THEN 'USDC'
            WHEN symbol_in IN ('WBTC', 'BTC', 'cbBTC') THEN 'WBTC'
            WHEN symbol_in IN ('WETH', 'ETH') THEN 'WETH'
            WHEN symbol_in IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') THEN 'SOL'
            WHEN symbol_in IN ('XAUt', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') THEN 'Gold'
            WHEN symbol_in IN ('USDe', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'sUSD', 'USDY') THEN 'Other stablecoins'
            ELSE 'Other crypto'
        END AS quote_asset,
        SUM(COALESCE(amount_out_usd, amount_in_usd)) AS volume,
        COUNT(DISTINCT tx_hash) AS trades
    FROM {{ source('ARBITRUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    WHERE
        {# Outlier filter: only when both USD sides are present #}
        (
            amount_in_usd IS NULL
            OR amount_out_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(amount_in_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(amount_out_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4
    {# Drops groups where all swaps are unpriced (both USD sides NULL); these contribute no useful volume #}
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── BSC (Flipside) ────────────────────────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'bsc' AS chain,
        platform AS dex,
        CASE
            WHEN symbol_in = 'USDT' THEN 'USDT'
            WHEN symbol_out = 'USDT' THEN 'Quote assets for USDT'
            WHEN symbol_in = 'USDC' THEN 'USDC'
            WHEN symbol_in IN ('WBTC', 'BTC', 'cbBTC') THEN 'WBTC'
            WHEN symbol_in IN ('WETH', 'ETH') THEN 'WETH'
            WHEN symbol_in IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') THEN 'SOL'
            WHEN symbol_in IN ('XAUt', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') THEN 'Gold'
            WHEN symbol_in IN ('USDe', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'sUSD', 'USDY') THEN 'Other stablecoins'
            ELSE 'Other crypto'
        END AS quote_asset,
        SUM(COALESCE(amount_out_usd, amount_in_usd)) AS volume,
        COUNT(DISTINCT tx_hash) AS trades
    FROM {{ source('BSC_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    WHERE
        {# Outlier filter: only when both USD sides are present #}
        (
            amount_in_usd IS NULL
            OR amount_out_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(amount_in_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(amount_out_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4
    {# Drops groups where all swaps are unpriced (both USD sides NULL); these contribute no useful volume #}
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── Solana (Flipside) — excludes pumpswap/pump.fun (pulled separately below)
       UPPER() applied for consistency with pumpswap/pump.fun sources #}
    SELECT
        block_timestamp::DATE AS date_day,
        'solana' AS chain,
        swap_program AS dex,
        CASE
            WHEN UPPER(swap_from_symbol) = 'USDT' THEN 'USDT'
            WHEN UPPER(swap_to_symbol) = 'USDT' THEN 'Quote assets for USDT'
            WHEN UPPER(swap_from_symbol) = 'USDC' THEN 'USDC'
            WHEN UPPER(swap_from_symbol) IN ('WBTC', 'BTC', 'CBBTC') THEN 'WBTC'
            WHEN UPPER(swap_from_symbol) IN ('WETH', 'ETH') THEN 'WETH'
            WHEN UPPER(swap_from_symbol) IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') THEN 'SOL'
            WHEN UPPER(swap_from_symbol) IN ('XAUT', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') THEN 'Gold'
            WHEN UPPER(swap_from_symbol) IN ('USDE', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'SUSD', 'USDY') THEN 'Other stablecoins'
            ELSE 'Other crypto'
        END AS quote_asset,
        SUM(COALESCE(swap_from_amount_usd, swap_to_amount_usd)) AS volume,
        COUNT(DISTINCT tx_id) AS trades
    FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
    WHERE
        {# Pumpswap and pump.fun pulled from Artemis models below to avoid
           non-deterministic row selection in Flipside's QUALIFY clause #}
        swap_program NOT IN ('pumpswap', 'pump.fun')
        {# Outlier filter: only when both USD sides are present #}
        AND (
            swap_from_amount_usd IS NULL
            OR swap_to_amount_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(swap_from_amount_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(swap_to_amount_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4
    {# Drops groups where all swaps are unpriced (both USD sides NULL); these contribute no useful volume #}
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── Solana / Pumpswap (Artemis ref) ───────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'solana' AS chain,
        'pumpswap' AS dex,
        CASE
            WHEN UPPER(swap_from_symbol) = 'USDT' THEN 'USDT'
            WHEN UPPER(swap_to_symbol) = 'USDT' THEN 'Quote assets for USDT'
            WHEN UPPER(swap_from_symbol) = 'USDC' THEN 'USDC'
            WHEN UPPER(swap_from_symbol) IN ('WBTC', 'BTC', 'CBBTC') THEN 'WBTC'
            WHEN UPPER(swap_from_symbol) IN ('WETH', 'ETH') THEN 'WETH'
            WHEN UPPER(swap_from_symbol) IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') THEN 'SOL'
            WHEN UPPER(swap_from_symbol) IN ('XAUT', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') THEN 'Gold'
            WHEN UPPER(swap_from_symbol) IN ('USDE', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'SUSD', 'USDY') THEN 'Other stablecoins'
            ELSE 'Other crypto'
        END AS quote_asset,
        SUM(COALESCE(swap_from_amount_usd, swap_to_amount_usd)) AS volume,
        COUNT(DISTINCT tx_id) AS trades
    FROM {{ ref('fact_pumpswap_trades') }}
    WHERE
        {# fee column is USD — filters out trades with protocol fees > $100 #}
        fee < 100
        {# Outlier filter: only when both USD sides are present #}
        AND (
            swap_from_amount_usd IS NULL
            OR swap_to_amount_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(swap_from_amount_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(swap_to_amount_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4
    {# Drops groups where all swaps are unpriced (both USD sides NULL); these contribute no useful volume #}
    HAVING volume IS NOT NULL

    UNION ALL

    {# ── Solana / Pump.fun (Artemis ref) ───────────────────────────────── #}
    SELECT
        block_timestamp::DATE AS date_day,
        'solana' AS chain,
        'pump.fun' AS dex,
        CASE
            WHEN UPPER(swap_from_symbol) = 'USDT' THEN 'USDT'
            WHEN UPPER(swap_to_symbol) = 'USDT' THEN 'Quote assets for USDT'
            WHEN UPPER(swap_from_symbol) = 'USDC' THEN 'USDC'
            WHEN UPPER(swap_from_symbol) IN ('WBTC', 'BTC', 'CBBTC') THEN 'WBTC'
            WHEN UPPER(swap_from_symbol) IN ('WETH', 'ETH') THEN 'WETH'
            WHEN UPPER(swap_from_symbol) IN ('SOL', 'WSOL', 'JITOSOL', 'MSOL', 'BSOL', 'JUPSOL') THEN 'SOL'
            WHEN UPPER(swap_from_symbol) IN ('XAUT', 'XAUT0', 'PAXG', 'XAUM', 'PGOLD') THEN 'Gold'
            WHEN UPPER(swap_from_symbol) IN ('USDE', 'USDS', 'DAI', 'FDUSD', 'BUIDL', 'USDTB', 'USD0', 'PYUSD', 'SUSD', 'USDY') THEN 'Other stablecoins'
            ELSE 'Other crypto'
        END AS quote_asset,
        SUM(COALESCE(swap_from_amount_usd, swap_to_amount_usd)) AS volume,
        COUNT(DISTINCT tx_id) AS trades
    FROM {{ ref('fact_pumpfun_trades_full_history') }}
    WHERE
        {# Outlier filter: only when both USD sides are present #}
        (
            swap_from_amount_usd IS NULL
            OR swap_to_amount_usd IS NULL
            OR ABS(
                LN(ABS(COALESCE(NULLIF(swap_from_amount_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(swap_to_amount_usd, 0), 1))) / LN(10)
            ) < 2
        )
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT DATEADD('day', -3, MAX(date_day)) FROM {{ this }})
        {% endif %}
    GROUP BY 1, 2, 3, 4
    {# Drops groups where all swaps are unpriced (both USD sides NULL); these contribute no useful volume #}
    HAVING volume IS NOT NULL
)

{# ---------------------------------------------------------------------------
   Final SELECT
   ---------------------------------------------------------------------------
   - Chain ID mapping: ethereum=1, bsc=56, base=8453, arbitrum=42161, solana=900
     (900 is an internal convention — Solana has no EVM chain ID)
   - Volume cap ($10B): no legitimate (date, chain, exchange, quote_asset) row
     should exceed this; rows above are erroneous price data
   - QUALIFY dedup: keeps 1 row per unique key combination, preferring the
     row with the highest volume. This is a safety net against UNION ALL edge
     cases producing near-duplicates (e.g. overlapping exchange names across
     sources); the GROUP BY should prevent within-source duplicates.
   -------------------------------------------------------------------------- #}
SELECT
    date_day,
    chain AS chain_name,
    CASE
        WHEN chain = 'ethereum' THEN 1
        WHEN chain = 'bsc' THEN 56
        WHEN chain = 'base' THEN 8453
        WHEN chain = 'arbitrum' THEN 42161
        WHEN chain = 'solana' THEN 900
    END AS chain_id,
    dex AS exchange_name,
    quote_asset,
    volume AS quote_volume_usd,
    trades
FROM all_dex
WHERE volume < 10000000000
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY date_day, chain_name, chain_id, exchange_name, quote_asset
    ORDER BY volume DESC
) = 1
