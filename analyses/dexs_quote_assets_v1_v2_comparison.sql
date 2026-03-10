-- =============================================================================
-- dexs_quote_assets v1 vs v2 Comparison
-- =============================================================================
-- v1 = dexs_quote_assets      (pre-PR#3163, legacy logic)
-- v2 = dexs_quote_assets_v2   (PR#3163 fixes: NULL-guard, Solana outlier filter,
--                               UPPER() case fix, dead HAVING removed)
--
-- Run each section independently in Snowflake.
-- =============================================================================


-- ─────────────────────────────────────────────────────────────────────────────
-- 1. OVERVIEW: Total row counts, volume, trades
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    'v1' AS version,
    COUNT(*) AS total_rows,
    COUNT(DISTINCT date_day) AS distinct_days,
    MIN(date_day) AS min_date,
    MAX(date_day) AS max_date,
    COUNT(DISTINCT chain_name) AS distinct_chains,
    COUNT(DISTINCT exchange_name) AS distinct_exchanges,
    COUNT(DISTINCT quote_asset) AS distinct_quote_assets,
    SUM(quote_volume_usd) AS total_volume_usd,
    SUM(trades) AS total_trades
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS

UNION ALL

SELECT
    'v2' AS version,
    COUNT(*) AS total_rows,
    COUNT(DISTINCT date_day) AS distinct_days,
    MIN(date_day) AS min_date,
    MAX(date_day) AS max_date,
    COUNT(DISTINCT chain_name) AS distinct_chains,
    COUNT(DISTINCT exchange_name) AS distinct_exchanges,
    COUNT(DISTINCT quote_asset) AS distinct_quote_assets,
    SUM(quote_volume_usd) AS total_volume_usd,
    SUM(trades) AS total_trades
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2
ORDER BY version;


-- ─────────────────────────────────────────────────────────────────────────────
-- 2. ROW COUNTS BY CHAIN
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    COALESCE(v1.chain_name, v2.chain_name) AS chain_name,
    v1.rows AS v1_rows,
    v2.rows AS v2_rows,
    v2.rows - v1.rows AS row_delta,
    ROUND(100.0 * (v2.rows - v1.rows) / NULLIF(v1.rows, 0), 2) AS row_delta_pct,
    v1.volume AS v1_volume_usd,
    v2.volume AS v2_volume_usd,
    v2.volume - v1.volume AS volume_delta_usd,
    ROUND(100.0 * (v2.volume - v1.volume) / NULLIF(v1.volume, 0), 2) AS volume_delta_pct,
    v1.trades AS v1_trades,
    v2.trades AS v2_trades,
    v2.trades - v1.trades AS trades_delta,
    ROUND(100.0 * (v2.trades - v1.trades) / NULLIF(v1.trades, 0), 2) AS trades_delta_pct
FROM (
    SELECT chain_name, COUNT(*) AS rows, SUM(quote_volume_usd) AS volume, SUM(trades) AS trades
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
    GROUP BY chain_name
) v1
FULL OUTER JOIN (
    SELECT chain_name, COUNT(*) AS rows, SUM(quote_volume_usd) AS volume, SUM(trades) AS trades
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2
    GROUP BY chain_name
) v2 ON v1.chain_name = v2.chain_name
ORDER BY COALESCE(v1.chain_name, v2.chain_name);


-- ─────────────────────────────────────────────────────────────────────────────
-- 3. ROW COUNTS BY QUOTE ASSET
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    COALESCE(v1.quote_asset, v2.quote_asset) AS quote_asset,
    v1.rows AS v1_rows,
    v2.rows AS v2_rows,
    v2.rows - v1.rows AS row_delta,
    ROUND(100.0 * (v2.rows - v1.rows) / NULLIF(v1.rows, 0), 2) AS row_delta_pct,
    v1.volume AS v1_volume_usd,
    v2.volume AS v2_volume_usd,
    v2.volume - v1.volume AS volume_delta_usd,
    ROUND(100.0 * (v2.volume - v1.volume) / NULLIF(v1.volume, 0), 2) AS volume_delta_pct,
    v1.trades AS v1_trades,
    v2.trades AS v2_trades,
    v2.trades - v1.trades AS trades_delta,
    ROUND(100.0 * (v2.trades - v1.trades) / NULLIF(v1.trades, 0), 2) AS trades_delta_pct
FROM (
    SELECT quote_asset, COUNT(*) AS rows, SUM(quote_volume_usd) AS volume, SUM(trades) AS trades
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
    GROUP BY quote_asset
) v1
FULL OUTER JOIN (
    SELECT quote_asset, COUNT(*) AS rows, SUM(quote_volume_usd) AS volume, SUM(trades) AS trades
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2
    GROUP BY quote_asset
) v2 ON v1.quote_asset = v2.quote_asset
ORDER BY COALESCE(v2.volume, 0) DESC;


-- ─────────────────────────────────────────────────────────────────────────────
-- 4. CHAIN x QUOTE ASSET CROSS-TAB
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    COALESCE(v1.chain_name, v2.chain_name) AS chain_name,
    COALESCE(v1.quote_asset, v2.quote_asset) AS quote_asset,
    v1.rows AS v1_rows,
    v2.rows AS v2_rows,
    v2.rows - v1.rows AS row_delta,
    ROUND(100.0 * (v2.rows - v1.rows) / NULLIF(v1.rows, 0), 2) AS row_delta_pct,
    v1.volume AS v1_volume_usd,
    v2.volume AS v2_volume_usd,
    v2.volume - v1.volume AS volume_delta_usd,
    ROUND(100.0 * (v2.volume - v1.volume) / NULLIF(v1.volume, 0), 2) AS volume_delta_pct,
    v1.trades AS v1_trades,
    v2.trades AS v2_trades,
    v2.trades - v1.trades AS trades_delta,
    ROUND(100.0 * (v2.trades - v1.trades) / NULLIF(v1.trades, 0), 2) AS trades_delta_pct
FROM (
    SELECT chain_name, quote_asset, COUNT(*) AS rows, SUM(quote_volume_usd) AS volume, SUM(trades) AS trades
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
    GROUP BY chain_name, quote_asset
) v1
FULL OUTER JOIN (
    SELECT chain_name, quote_asset, COUNT(*) AS rows, SUM(quote_volume_usd) AS volume, SUM(trades) AS trades
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2
    GROUP BY chain_name, quote_asset
) v2 ON v1.chain_name = v2.chain_name AND v1.quote_asset = v2.quote_asset
ORDER BY ABS(COALESCE(v2.volume, 0) - COALESCE(v1.volume, 0)) DESC;


-- ─────────────────────────────────────────────────────────────────────────────
-- 5. DAILY DELTAS BY CHAIN
--    Full outer join on the unique key, compute per-day per-chain volume/trade delta
-- ─────────────────────────────────────────────────────────────────────────────

WITH v1_daily AS (
    SELECT
        date_day,
        chain_name,
        SUM(quote_volume_usd) AS volume,
        SUM(trades) AS trades,
        COUNT(*) AS rows
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
    GROUP BY date_day, chain_name
),
v2_daily AS (
    SELECT
        date_day,
        chain_name,
        SUM(quote_volume_usd) AS volume,
        SUM(trades) AS trades,
        COUNT(*) AS rows
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2
    GROUP BY date_day, chain_name
)
SELECT
    COALESCE(v1.date_day, v2.date_day) AS date_day,
    COALESCE(v1.chain_name, v2.chain_name) AS chain_name,
    v1.rows AS v1_rows,
    v2.rows AS v2_rows,
    v2.rows - v1.rows AS row_delta,
    v1.volume AS v1_volume,
    v2.volume AS v2_volume,
    v2.volume - v1.volume AS volume_delta,
    ROUND(100.0 * (v2.volume - v1.volume) / NULLIF(v1.volume, 0), 2) AS volume_delta_pct,
    v1.trades AS v1_trades,
    v2.trades AS v2_trades,
    v2.trades - v1.trades AS trades_delta,
    ROUND(100.0 * (v2.trades - v1.trades) / NULLIF(v1.trades, 0), 2) AS trades_delta_pct
FROM v1_daily v1
FULL OUTER JOIN v2_daily v2
    ON v1.date_day = v2.date_day AND v1.chain_name = v2.chain_name
ORDER BY COALESCE(v1.date_day, v2.date_day) DESC, COALESCE(v1.chain_name, v2.chain_name)
LIMIT 500;


-- ─────────────────────────────────────────────────────────────────────────────
-- 6. DAILY DELTAS BY QUOTE ASSET
-- ─────────────────────────────────────────────────────────────────────────────

WITH v1_daily AS (
    SELECT
        date_day,
        quote_asset,
        SUM(quote_volume_usd) AS volume,
        SUM(trades) AS trades,
        COUNT(*) AS rows
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
    GROUP BY date_day, quote_asset
),
v2_daily AS (
    SELECT
        date_day,
        quote_asset,
        SUM(quote_volume_usd) AS volume,
        SUM(trades) AS trades,
        COUNT(*) AS rows
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2
    GROUP BY date_day, quote_asset
)
SELECT
    COALESCE(v1.date_day, v2.date_day) AS date_day,
    COALESCE(v1.quote_asset, v2.quote_asset) AS quote_asset,
    v1.rows AS v1_rows,
    v2.rows AS v2_rows,
    v2.rows - v1.rows AS row_delta,
    v1.volume AS v1_volume,
    v2.volume AS v2_volume,
    v2.volume - v1.volume AS volume_delta,
    ROUND(100.0 * (v2.volume - v1.volume) / NULLIF(v1.volume, 0), 2) AS volume_delta_pct,
    v1.trades AS v1_trades,
    v2.trades AS v2_trades,
    v2.trades - v1.trades AS trades_delta,
    ROUND(100.0 * (v2.trades - v1.trades) / NULLIF(v1.trades, 0), 2) AS trades_delta_pct
FROM v1_daily v1
FULL OUTER JOIN v2_daily v2
    ON v1.date_day = v2.date_day AND v1.quote_asset = v2.quote_asset
ORDER BY COALESCE(v1.date_day, v2.date_day) DESC, COALESCE(v1.quote_asset, v2.quote_asset)
LIMIT 500;


-- ─────────────────────────────────────────────────────────────────────────────
-- 7. DAILY DELTAS BY CHAIN x QUOTE ASSET (full grain)
--    This is the most granular daily comparison.
-- ─────────────────────────────────────────────────────────────────────────────

WITH v1_daily AS (
    SELECT
        date_day,
        chain_name,
        quote_asset,
        SUM(quote_volume_usd) AS volume,
        SUM(trades) AS trades,
        COUNT(*) AS rows
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
    GROUP BY date_day, chain_name, quote_asset
),
v2_daily AS (
    SELECT
        date_day,
        chain_name,
        quote_asset,
        SUM(quote_volume_usd) AS volume,
        SUM(trades) AS trades,
        COUNT(*) AS rows
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2
    GROUP BY date_day, chain_name, quote_asset
)
SELECT
    COALESCE(v1.date_day, v2.date_day) AS date_day,
    COALESCE(v1.chain_name, v2.chain_name) AS chain_name,
    COALESCE(v1.quote_asset, v2.quote_asset) AS quote_asset,
    v1.rows AS v1_rows,
    v2.rows AS v2_rows,
    COALESCE(v2.rows, 0) - COALESCE(v1.rows, 0) AS row_delta,
    v1.volume AS v1_volume,
    v2.volume AS v2_volume,
    COALESCE(v2.volume, 0) - COALESCE(v1.volume, 0) AS volume_delta,
    ROUND(100.0 * (COALESCE(v2.volume, 0) - COALESCE(v1.volume, 0)) / NULLIF(v1.volume, 0), 2) AS volume_delta_pct,
    v1.trades AS v1_trades,
    v2.trades AS v2_trades,
    COALESCE(v2.trades, 0) - COALESCE(v1.trades, 0) AS trades_delta,
    ROUND(100.0 * (COALESCE(v2.trades, 0) - COALESCE(v1.trades, 0)) / NULLIF(v1.trades, 0), 2) AS trades_delta_pct
FROM v1_daily v1
FULL OUTER JOIN v2_daily v2
    ON v1.date_day = v2.date_day
    AND v1.chain_name = v2.chain_name
    AND v1.quote_asset = v2.quote_asset
ORDER BY COALESCE(v1.date_day, v2.date_day) DESC, chain_name, quote_asset
LIMIT 1000;


-- ─────────────────────────────────────────────────────────────────────────────
-- 8. ROW-LEVEL FULL OUTER JOIN ON UNIQUE KEY
--    Shows exact-key matches, v1-only rows (dropped), v2-only rows (gained)
-- ─────────────────────────────────────────────────────────────────────────────

WITH matched AS (
    SELECT
        COALESCE(v1.date_day, v2.date_day) AS date_day,
        COALESCE(v1.chain_name, v2.chain_name) AS chain_name,
        COALESCE(v1.chain_id, v2.chain_id) AS chain_id,
        COALESCE(v1.exchange_name, v2.exchange_name) AS exchange_name,
        COALESCE(v1.quote_asset, v2.quote_asset) AS quote_asset,
        CASE
            WHEN v1.date_day IS NULL THEN 'v2_only'
            WHEN v2.date_day IS NULL THEN 'v1_only'
            ELSE 'both'
        END AS match_status,
        v1.quote_volume_usd AS v1_volume,
        v2.quote_volume_usd AS v2_volume,
        COALESCE(v2.quote_volume_usd, 0) - COALESCE(v1.quote_volume_usd, 0) AS volume_delta,
        v1.trades AS v1_trades,
        v2.trades AS v2_trades,
        COALESCE(v2.trades, 0) - COALESCE(v1.trades, 0) AS trades_delta
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS v1
    FULL OUTER JOIN PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2 v2
        ON v1.date_day = v2.date_day
        AND v1.chain_name = v2.chain_name
        AND v1.chain_id = v2.chain_id
        AND v1.exchange_name = v2.exchange_name
        AND v1.quote_asset = v2.quote_asset
)
SELECT
    match_status,
    COUNT(*) AS row_count,
    SUM(COALESCE(v1_volume, 0)) AS v1_total_volume,
    SUM(COALESCE(v2_volume, 0)) AS v2_total_volume,
    SUM(volume_delta) AS net_volume_delta,
    SUM(COALESCE(v1_trades, 0)) AS v1_total_trades,
    SUM(COALESCE(v2_trades, 0)) AS v2_total_trades,
    SUM(trades_delta) AS net_trades_delta
FROM matched
GROUP BY match_status
ORDER BY match_status;


-- ─────────────────────────────────────────────────────────────────────────────
-- 9. LARGEST VOLUME DELTAS (row-level)
--    Where do v1 and v2 disagree the most in absolute dollar terms?
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    COALESCE(v1.date_day, v2.date_day) AS date_day,
    COALESCE(v1.chain_name, v2.chain_name) AS chain_name,
    COALESCE(v1.exchange_name, v2.exchange_name) AS exchange_name,
    COALESCE(v1.quote_asset, v2.quote_asset) AS quote_asset,
    CASE
        WHEN v1.date_day IS NULL THEN 'v2_only'
        WHEN v2.date_day IS NULL THEN 'v1_only'
        ELSE 'both'
    END AS match_status,
    v1.quote_volume_usd AS v1_volume,
    v2.quote_volume_usd AS v2_volume,
    COALESCE(v2.quote_volume_usd, 0) - COALESCE(v1.quote_volume_usd, 0) AS volume_delta,
    ROUND(100.0 * (COALESCE(v2.quote_volume_usd, 0) - COALESCE(v1.quote_volume_usd, 0))
        / NULLIF(v1.quote_volume_usd, 0), 2) AS volume_delta_pct,
    v1.trades AS v1_trades,
    v2.trades AS v2_trades
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS v1
FULL OUTER JOIN PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2 v2
    ON v1.date_day = v2.date_day
    AND v1.chain_name = v2.chain_name
    AND v1.chain_id = v2.chain_id
    AND v1.exchange_name = v2.exchange_name
    AND v1.quote_asset = v2.quote_asset
ORDER BY ABS(COALESCE(v2.quote_volume_usd, 0) - COALESCE(v1.quote_volume_usd, 0)) DESC
LIMIT 200;


-- ─────────────────────────────────────────────────────────────────────────────
-- 10. V2-ONLY ROWS: What did v2 add that v1 didn't have?
--     Grouped by chain + quote_asset to see the pattern
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    v2.chain_name,
    v2.quote_asset,
    COUNT(*) AS new_rows,
    SUM(v2.quote_volume_usd) AS new_volume_usd,
    SUM(v2.trades) AS new_trades,
    MIN(v2.date_day) AS earliest_date,
    MAX(v2.date_day) AS latest_date
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2 v2
LEFT JOIN PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS v1
    ON v1.date_day = v2.date_day
    AND v1.chain_name = v2.chain_name
    AND v1.chain_id = v2.chain_id
    AND v1.exchange_name = v2.exchange_name
    AND v1.quote_asset = v2.quote_asset
WHERE v1.date_day IS NULL
GROUP BY v2.chain_name, v2.quote_asset
ORDER BY new_volume_usd DESC;


-- ─────────────────────────────────────────────────────────────────────────────
-- 11. V1-ONLY ROWS: What did v1 have that v2 dropped?
--     (Should be minimal — v2 is strictly additive except for dedup changes)
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    v1.chain_name,
    v1.quote_asset,
    COUNT(*) AS dropped_rows,
    SUM(v1.quote_volume_usd) AS dropped_volume_usd,
    SUM(v1.trades) AS dropped_trades,
    MIN(v1.date_day) AS earliest_date,
    MAX(v1.date_day) AS latest_date
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS v1
LEFT JOIN PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2 v2
    ON v1.date_day = v2.date_day
    AND v1.chain_name = v2.chain_name
    AND v1.chain_id = v2.chain_id
    AND v1.exchange_name = v2.exchange_name
    AND v1.quote_asset = v2.quote_asset
WHERE v2.date_day IS NULL
GROUP BY v1.chain_name, v1.quote_asset
ORDER BY dropped_volume_usd DESC;


-- ─────────────────────────────────────────────────────────────────────────────
-- 12. MATCHED ROWS WITH VOLUME CHANGE > 1%
--     For keys that exist in both, where does the volume actually differ?
--     This isolates the effect of the outlier filter change on matched rows.
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    v1.date_day,
    v1.chain_name,
    v1.exchange_name,
    v1.quote_asset,
    v1.quote_volume_usd AS v1_volume,
    v2.quote_volume_usd AS v2_volume,
    v2.quote_volume_usd - v1.quote_volume_usd AS volume_delta,
    ROUND(100.0 * (v2.quote_volume_usd - v1.quote_volume_usd) / NULLIF(v1.quote_volume_usd, 0), 2) AS volume_delta_pct,
    v1.trades AS v1_trades,
    v2.trades AS v2_trades,
    v2.trades - v1.trades AS trades_delta
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS v1
INNER JOIN PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2 v2
    ON v1.date_day = v2.date_day
    AND v1.chain_name = v2.chain_name
    AND v1.chain_id = v2.chain_id
    AND v1.exchange_name = v2.exchange_name
    AND v1.quote_asset = v2.quote_asset
WHERE ABS(v2.quote_volume_usd - v1.quote_volume_usd) / NULLIF(v1.quote_volume_usd, 0) > 0.01
ORDER BY ABS(v2.quote_volume_usd - v1.quote_volume_usd) DESC
LIMIT 200;


-- ─────────────────────────────────────────────────────────────────────────────
-- 13. SOLANA CASE-SENSITIVITY CHECK
--     v2 applies UPPER() on Solana symbols. Did this cause quote_asset merges?
--     Compare Solana exchange counts between v1 and v2.
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    'v1' AS version,
    exchange_name,
    quote_asset,
    COUNT(*) AS rows,
    SUM(quote_volume_usd) AS volume
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
WHERE chain_name = 'solana'
GROUP BY exchange_name, quote_asset

UNION ALL

SELECT
    'v2' AS version,
    exchange_name,
    quote_asset,
    COUNT(*) AS rows,
    SUM(quote_volume_usd) AS volume
FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2
WHERE chain_name = 'solana'
GROUP BY exchange_name, quote_asset
ORDER BY exchange_name, quote_asset, version
LIMIT 200;


-- ─────────────────────────────────────────────────────────────────────────────
-- 14. AGGREGATE DAILY TIMESERIES (for charting)
--     Total daily volume v1 vs v2 — good for a quick line chart comparison
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    COALESCE(v1.date_day, v2.date_day) AS date_day,
    v1.volume AS v1_daily_volume,
    v2.volume AS v2_daily_volume,
    COALESCE(v2.volume, 0) - COALESCE(v1.volume, 0) AS daily_volume_delta,
    ROUND(100.0 * (COALESCE(v2.volume, 0) - COALESCE(v1.volume, 0)) / NULLIF(v1.volume, 0), 2) AS daily_volume_delta_pct,
    v1.trades AS v1_daily_trades,
    v2.trades AS v2_daily_trades,
    COALESCE(v2.trades, 0) - COALESCE(v1.trades, 0) AS daily_trades_delta
FROM (
    SELECT date_day, SUM(quote_volume_usd) AS volume, SUM(trades) AS trades
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS
    GROUP BY date_day
) v1
FULL OUTER JOIN (
    SELECT date_day, SUM(quote_volume_usd) AS volume, SUM(trades) AS trades
    FROM PC_DBT_DB.PROD.DEXS_QUOTE_ASSETS_V2
    GROUP BY date_day
) v2 ON v1.date_day = v2.date_day
ORDER BY date_day DESC
LIMIT 365;


-- ─────────────────────────────────────────────────────────────────────────────
-- 15. PROOF: NULL-GUARD EFFECT (BSC)
--     Shows raw BSC swaps where one USD side is NULL and the other is not.
--     These are the swaps v1 was rejecting and v2 now includes.
--     The old filter evaluated: |log10(COALESCE(NULL,1)) - log10(amount)| < 2
--     which becomes |0 - log10(amount)| < 2, rejecting any swap > $100.
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    block_timestamp::DATE AS date_day,
    platform,
    symbol_in,
    symbol_out,
    amount_in_usd,
    amount_out_usd,
    COALESCE(amount_out_usd, amount_in_usd) AS volume_used,
    CASE
        WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 'one_side_null'
        ELSE 'both_priced'
    END AS pricing_status,
    -- Old filter result (v1): NULL treated as log10(1)=0
    CASE
        WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN
            ABS(
                LN(ABS(COALESCE(NULLIF(amount_in_usd, 0), 1))) / LN(10)
                - LN(ABS(COALESCE(NULLIF(amount_out_usd, 0), 1))) / LN(10)
            )
        ELSE NULL
    END AS old_filter_log_ratio,
    CASE
        WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN
            CASE
                WHEN ABS(
                    LN(ABS(COALESCE(NULLIF(amount_in_usd, 0), 1))) / LN(10)
                    - LN(ABS(COALESCE(NULLIF(amount_out_usd, 0), 1))) / LN(10)
                ) < 2 THEN 'PASS'
                ELSE 'REJECT'
            END
        ELSE 'N/A (both priced)'
    END AS v1_filter_verdict
FROM BSC_FLIPSIDE.DEFI.EZ_DEX_SWAPS
WHERE block_timestamp::DATE = '2025-12-27'
  AND platform = 'pancakeswap-v2'
  AND (amount_in_usd IS NULL OR amount_out_usd IS NULL)
  AND COALESCE(amount_out_usd, amount_in_usd) > 100
ORDER BY COALESCE(amount_out_usd, amount_in_usd) DESC
LIMIT 50;


-- ─────────────────────────────────────────────────────────────────────────────
-- 16. PROOF: SOLANA OUTLIER FILTER EFFECT
--     Shows raw Solana swaps that fail the log-ratio outlier check.
--     v1 had NO outlier filter on Solana — these inflated volumes.
--     v2 now filters them out (|log10(in) - log10(out)| >= 2 means >100x ratio).
-- ─────────────────────────────────────────────────────────────────────────────

SELECT
    block_timestamp::DATE AS date_day,
    swap_program,
    swap_from_symbol,
    swap_to_symbol,
    swap_from_amount_usd,
    swap_to_amount_usd,
    COALESCE(swap_from_amount_usd, swap_to_amount_usd) AS volume_used,
    ABS(
        LN(ABS(COALESCE(NULLIF(swap_from_amount_usd, 0), 1))) / LN(10)
        - LN(ABS(COALESCE(NULLIF(swap_to_amount_usd, 0), 1))) / LN(10)
    ) AS log_ratio,
    swap_from_amount_usd / NULLIF(swap_to_amount_usd, 0) AS usd_ratio
FROM SOLANA_FLIPSIDE.DEFI.EZ_DEX_SWAPS
WHERE block_timestamp::DATE = '2024-04-11'
  AND swap_program = 'Raydium Liquidity Pool V4'
  AND swap_from_amount_usd IS NOT NULL
  AND swap_to_amount_usd IS NOT NULL
  AND ABS(
      LN(ABS(COALESCE(NULLIF(swap_from_amount_usd, 0), 1))) / LN(10)
      - LN(ABS(COALESCE(NULLIF(swap_to_amount_usd, 0), 1))) / LN(10)
  ) >= 2
ORDER BY COALESCE(swap_from_amount_usd, swap_to_amount_usd) DESC
LIMIT 50;


-- ─────────────────────────────────────────────────────────────────────────────
-- 17. PROOF: "OTHER CRYPTO" NULL RATE BY CHAIN
--     Shows what % of swaps have NULL USD on at least one side,
--     broken down by chain. Explains why BSC/Base saw the biggest gains.
-- ─────────────────────────────────────────────────────────────────────────────

-- BSC
SELECT
    'bsc' AS chain,
    COUNT(*) AS total_swaps,
    SUM(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 ELSE 0 END) AS null_usd_swaps,
    ROUND(100.0 * SUM(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 ELSE 0 END) / COUNT(*), 2) AS null_pct,
    SUM(CASE WHEN amount_in_usd IS NULL AND amount_out_usd IS NULL THEN 1 ELSE 0 END) AS both_null,
    SUM(CASE WHEN (amount_in_usd IS NULL) != (amount_out_usd IS NULL) THEN 1 ELSE 0 END) AS one_side_null
FROM BSC_FLIPSIDE.DEFI.EZ_DEX_SWAPS
WHERE block_timestamp >= '2025-12-01' AND block_timestamp < '2026-01-01'

UNION ALL

-- Base
SELECT
    'base' AS chain,
    COUNT(*) AS total_swaps,
    SUM(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 ELSE 0 END) AS null_usd_swaps,
    ROUND(100.0 * SUM(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 ELSE 0 END) / COUNT(*), 2) AS null_pct,
    SUM(CASE WHEN amount_in_usd IS NULL AND amount_out_usd IS NULL THEN 1 ELSE 0 END) AS both_null,
    SUM(CASE WHEN (amount_in_usd IS NULL) != (amount_out_usd IS NULL) THEN 1 ELSE 0 END) AS one_side_null
FROM BASE_FLIPSIDE.DEFI.EZ_DEX_SWAPS
WHERE block_timestamp >= '2025-12-01' AND block_timestamp < '2026-01-01'

UNION ALL

-- Ethereum
SELECT
    'ethereum' AS chain,
    COUNT(*) AS total_swaps,
    SUM(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 ELSE 0 END) AS null_usd_swaps,
    ROUND(100.0 * SUM(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 ELSE 0 END) / COUNT(*), 2) AS null_pct,
    SUM(CASE WHEN amount_in_usd IS NULL AND amount_out_usd IS NULL THEN 1 ELSE 0 END) AS both_null,
    SUM(CASE WHEN (amount_in_usd IS NULL) != (amount_out_usd IS NULL) THEN 1 ELSE 0 END) AS one_side_null
FROM ETHEREUM_FLIPSIDE.DEFI.EZ_DEX_SWAPS
WHERE block_timestamp >= '2025-12-01' AND block_timestamp < '2026-01-01'

UNION ALL

-- Arbitrum
SELECT
    'arbitrum' AS chain,
    COUNT(*) AS total_swaps,
    SUM(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 ELSE 0 END) AS null_usd_swaps,
    ROUND(100.0 * SUM(CASE WHEN amount_in_usd IS NULL OR amount_out_usd IS NULL THEN 1 ELSE 0 END) / COUNT(*), 2) AS null_pct,
    SUM(CASE WHEN amount_in_usd IS NULL AND amount_out_usd IS NULL THEN 1 ELSE 0 END) AS both_null,
    SUM(CASE WHEN (amount_in_usd IS NULL) != (amount_out_usd IS NULL) THEN 1 ELSE 0 END) AS one_side_null
FROM ARBITRUM_FLIPSIDE.DEFI.EZ_DEX_SWAPS
WHERE block_timestamp >= '2025-12-01' AND block_timestamp < '2026-01-01'

ORDER BY null_pct DESC;
