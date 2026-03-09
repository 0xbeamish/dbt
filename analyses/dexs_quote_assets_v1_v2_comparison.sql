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
