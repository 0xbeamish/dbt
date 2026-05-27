-- Phase 1.6 — Emitted-data coverage cross-check for the
-- expand-stablecoin-universe skill.
--
-- Parameterized by:
--   <CHAIN_UPPER>  per-chain table FQN substring (e.g. ETHEREUM, MONAD)
--   <CHAIN_LOWER>  chain filter literal in cross-chain agg + nextgen dim
--                  (e.g. 'ethereum', 'monad')
-- Replace both per invocation.
--
-- The hardcoded per-chain emitted-data arms below are the **canonical**
-- pattern set (see references/canonical-legacy-patterns.md §3). Phase 0b's
-- semantic discovery may surface additional emitted-data artifacts under
-- non-canonical names — the skill should add CTE arms for those at runtime
-- before running this query. The canonical set covers ~99% of chains.
--
-- Purpose: catch (contract_address, chain) pairs that have observed data
-- in the legacy emitted-data tables but are missing from either
-- FACT_<CHAIN>_STABLECOIN_CONTRACTS (legacy metadata) or
-- GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS (nextgen seed-driven dim).
--
-- The intersection MISSING_FROM_LEGACY_META + MISSING_FROM_NEXTGEN_SEED is
-- the hardening payoff case — contracts that have live activity but neither
-- authority knows about them. Such rows are blocking findings: skill exits
-- before Phase 5 with an analyst-review report.
--
-- BLOCKING DECISION SOURCE: Query A (full sweep, all per-chain emitted-data
-- arms + cross-chain agg). Query B is the same sweep narrowed to the blocking
-- subset for fast visual scan, but Query A is the authoritative input — its
-- per-chain arms catch contracts present in FACT_<CHAIN>_STABLECOIN_BALANCES
-- but lagging the cross-chain agg, which Query B would miss if it used the
-- agg arm alone.
--
-- DATE LOOKBACK: per-chain emitted-data CTEs apply
-- `WHERE date >= DATEADD('year', -1, CURRENT_DATE)` to cap scan cost on
-- multi-year chains. A contract silent for >1 year is either in the seed
-- already (no action) or was an aborted onboarding (silence itself is
-- evidence it shouldn't be in scope). Cross-chain agg + nextgen dim +
-- legacy meta are small enough that no lookback is needed.
--
-- Read-only. All queries respect CLAUDE.md "Query Discipline" via bounded
-- aggregations and explicit LIMIT clauses.
--
-- IMPORTANT: If FACT_<CHAIN>_STABLECOIN_<...> per-chain tables do not exist
-- for the chain (Phase 0 step 3 returned a partial set), drop the matching
-- CTE arms — the cross-chain agg arm (emitted_xchain) and the nextgen-dim
-- join still work standalone.

----------------------------------------------------------------
-- Query A — Full coverage cross-check (authoritative)
-- One row per (src, contract_address) tuple, joined to both authority
-- tables. Status columns drive the action table in SKILL.md Phase 1.6.
-- Filter to status_pair = ('MISSING_FROM_LEGACY_META', 'MISSING_FROM_NEXTGEN_SEED')
-- post-hoc to extract the blocking subset.
----------------------------------------------------------------
WITH emitted_per_chain AS (
  SELECT 'balances'  AS src, LOWER(contract_address) AS contract_address, MAX(symbol) AS symbol,
         MIN(date) AS first_date, MAX(date) AS last_date, COUNT(DISTINCT date) AS day_count
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_BALANCES
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
  GROUP BY 1, 2
  UNION ALL
  SELECT 'metrics_all', LOWER(contract_address), MAX(symbol),
         MIN(date), MAX(date), COUNT(DISTINCT date)
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_METRICS_ALL
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
  GROUP BY 1, 2
  UNION ALL
  SELECT 'metrics_artemis', LOWER(contract_address), MAX(symbol),
         MIN(date), MAX(date), COUNT(DISTINCT date)
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_METRICS_ARTEMIS
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
  GROUP BY 1, 2
  UNION ALL
  SELECT 'metrics_p2p', LOWER(contract_address), MAX(symbol),
         MIN(date), MAX(date), COUNT(DISTINCT date)
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_METRICS_P2P
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
  GROUP BY 1, 2
  UNION ALL
  SELECT 'transfers', LOWER(contract_address), MAX(symbol),
         MIN(date), MAX(date), COUNT(DISTINCT date)
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_TRANSFERS
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
  GROUP BY 1, 2
  UNION ALL
  -- P2P-classified transfer subset. Distinct from `_TRANSFERS` —
  -- contracts present in P2P but absent from the broader transfer set DO exist.
  -- SCHEMA NOTE: this table is per-tx EVENT grain (emitted by
  -- macros/p2p/p2p_stablecoin_transfers.sql) — its columns are
  -- token_address (= the stablecoin contract) + block_timestamp, NOT the
  -- contract_address/symbol/date shape of the daily-rollup arms above. The
  -- shape is uniform across chains (single macro origin). Alias
  -- token_address -> contract_address, derive date from block_timestamp,
  -- NULL the symbol (the coverage join key is the address, not the symbol).
  SELECT 'p2p_transfers', LOWER(token_address), CAST(NULL AS VARCHAR),
         MIN(block_timestamp::date), MAX(block_timestamp::date), COUNT(DISTINCT block_timestamp::date)
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_P2P_STABLECOIN_TRANSFERS
  WHERE block_timestamp::date >= DATEADD('year', -1, CURRENT_DATE)
  GROUP BY 1, 2
),
emitted_xchain AS (
  SELECT 'agg_xchain_labeled' AS src, LOWER(contract_address) AS contract_address,
         MAX(symbol) AS symbol,
         MIN(date) AS first_date, MAX(date) AS last_date, COUNT(DISTINCT date) AS day_count
  FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
  WHERE chain = '<CHAIN_LOWER>'
  GROUP BY 1, 2
),
legacy_meta AS (
  SELECT LOWER(contract_address) AS contract_address, symbol
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_CONTRACTS
),
nextgen_dim AS (
  SELECT LOWER(contract_address) AS contract_address, token_symbol AS symbol
  FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
  WHERE chain = '<CHAIN_LOWER>'
    AND is_current = TRUE
    AND asset_class = 'stablecoin'
    AND contract_type = 'token'
)
SELECT
  e.src,
  e.contract_address,
  e.symbol,
  e.first_date,
  e.last_date,
  e.day_count,
  CASE WHEN lm.contract_address IS NULL THEN 'MISSING_FROM_LEGACY_META' ELSE 'in_legacy_meta' END AS legacy_meta_status,
  CASE WHEN ng.contract_address IS NULL THEN 'MISSING_FROM_NEXTGEN_SEED' ELSE 'in_nextgen_seed' END AS nextgen_seed_status
FROM (
  SELECT * FROM emitted_per_chain
  UNION ALL
  SELECT * FROM emitted_xchain
) e
LEFT JOIN legacy_meta lm USING (contract_address)
LEFT JOIN nextgen_dim ng USING (contract_address)
ORDER BY nextgen_seed_status DESC, legacy_meta_status DESC, e.contract_address, e.src
LIMIT 5000;


----------------------------------------------------------------
-- Query B — Blocking-finding subset (mirrors Query A's source set)
-- Same source-set as Query A (per-chain emitted-data + cross-chain agg),
-- post-aggregated to one row per contract_address and filtered to the
-- blocking status pair. Use this for a fast visual scan of just the
-- blocking findings; the blocking decision is logically equivalent to
-- "Query A WHERE legacy_meta_status='MISSING_FROM_LEGACY_META' AND
-- nextgen_seed_status='MISSING_FROM_NEXTGEN_SEED'".
----------------------------------------------------------------
WITH emitted AS (
  SELECT LOWER(contract_address) AS contract_address, symbol, date
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_BALANCES
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
  UNION ALL
  SELECT LOWER(contract_address), symbol, date
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_METRICS_ALL
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
  UNION ALL
  SELECT LOWER(contract_address), symbol, date
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_METRICS_ARTEMIS
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
  UNION ALL
  SELECT LOWER(contract_address), symbol, date
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_METRICS_P2P
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
  UNION ALL
  SELECT LOWER(contract_address), symbol, date
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_TRANSFERS
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
  UNION ALL
  -- per-tx EVENT grain: token_address + block_timestamp (see Query A schema note)
  SELECT LOWER(token_address), CAST(NULL AS VARCHAR), block_timestamp::date
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_P2P_STABLECOIN_TRANSFERS
  WHERE block_timestamp::date >= DATEADD('year', -1, CURRENT_DATE)
  UNION ALL
  SELECT LOWER(contract_address), symbol, date
  FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
  WHERE chain = '<CHAIN_LOWER>'
),
emitted_rolled AS (
  SELECT contract_address, MAX(symbol) AS symbol,
         MIN(date) AS first_date, MAX(date) AS last_date,
         COUNT(DISTINCT date) AS day_count
  FROM emitted
  GROUP BY 1
),
legacy_meta AS (
  SELECT LOWER(contract_address) AS contract_address
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_CONTRACTS
),
nextgen_dim AS (
  SELECT LOWER(contract_address) AS contract_address
  FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
  WHERE chain = '<CHAIN_LOWER>'
    AND is_current = TRUE
    AND asset_class = 'stablecoin'
    AND contract_type = 'token'
)
SELECT e.contract_address, e.symbol, e.first_date, e.last_date, e.day_count
FROM emitted_rolled e
LEFT JOIN legacy_meta lm USING (contract_address)
LEFT JOIN nextgen_dim ng USING (contract_address)
WHERE lm.contract_address IS NULL
  AND ng.contract_address IS NULL
ORDER BY e.day_count DESC, e.contract_address
LIMIT 100;


----------------------------------------------------------------
-- Query C — Ghost contracts (informational)
-- Contracts that exist in legacy metadata OR nextgen seed but have NO
-- emitted-data rows in any of the per-chain or cross-chain tables within
-- the lookback window.
-- Not blocking — usually a legacy-data-quality observation (e.g. suUSD
-- on monad: declared in _CONTRACTS, 1 transfer day, no balance/metrics
-- rows). Note in the inventory doc.
----------------------------------------------------------------
WITH emitted_raw AS (
  SELECT LOWER(contract_address) AS contract_address
  FROM PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS
  WHERE chain = '<CHAIN_LOWER>'
  UNION ALL
  SELECT LOWER(contract_address)
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_TRANSFERS
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
  UNION ALL
  -- per-tx EVENT grain: token_address + block_timestamp (see Query A schema note)
  SELECT LOWER(token_address)
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_P2P_STABLECOIN_TRANSFERS
  WHERE block_timestamp::date >= DATEADD('year', -1, CURRENT_DATE)
  UNION ALL
  SELECT LOWER(contract_address)
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_BALANCES
  WHERE date >= DATEADD('year', -1, CURRENT_DATE)
),
emitted AS (
  SELECT DISTINCT contract_address FROM emitted_raw
),
authorities AS (
  SELECT 'legacy_meta' AS src, LOWER(contract_address) AS contract_address, symbol
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_CONTRACTS
  UNION ALL
  SELECT 'nextgen_seed', LOWER(contract_address), token_symbol
  FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
  WHERE chain = '<CHAIN_LOWER>'
    AND is_current = TRUE
    AND asset_class = 'stablecoin'
    AND contract_type = 'token'
)
SELECT a.src, a.contract_address, a.symbol
FROM authorities a
LEFT JOIN emitted e USING (contract_address)
WHERE e.contract_address IS NULL
ORDER BY a.contract_address, a.src
LIMIT 100;


----------------------------------------------------------------
-- Query D — Independent-source discovery via the Tether _STANDARD_ feed
-- (NON-BLOCKING, analyst-triage only)
--
-- WHY THIS IS DIFFERENT FROM QUERIES A/B/C:
-- Every CTE in Query A is downstream of FACT_<CHAIN>_STABLECOIN_CONTRACTS
-- (the per-chain _STABLECOIN_* tables filter `WHERE contract_address IN
-- (SELECT contract_address FROM _stablecoin_contracts)`; the cross-chain
-- aggs are built from them). They are therefore CIRCULAR with the universe
-- definition: they can only catch refactor-drift (a contract dropped from
-- _CONTRACTS while stale rows linger), never a stablecoin that was NEVER in
-- _CONTRACTS.
--
-- FACT_<CHAIN>_TRANSFERS_STANDARD_8D737A18 is a legacy Tether-customer
-- transfer pipeline (8d737a18 = customer/job id, NOT a token hash) — an
-- INDEPENDENT source not derived from our stablecoin universe. It is the
-- only arm here that can surface a genuinely-unknown stablecoin.
--
-- CAVEAT — NOISE: it is a BROAD multi-token feed (native token, wrapped
-- native, memecoins, …), NOT stablecoin-scoped. The residual below WILL be
-- mostly non-stablecoin. This query is NON-BLOCKING and exists for analyst
-- triage only — do NOT fold it into Query A's blocking decision.
--
-- AVAILABILITY: only the ~7 chains the Tether deliverable covered have this
-- table (aptos, celo, hyperevm, kaia, plasma, solana, ton). If it does not
-- exist for <CHAIN>, SKIP this query entirely.
--
-- SCHEMA: the day column is DATE_DAY (not `date`). If the table carries a
-- `symbol` column, add `MAX(symbol)` to aid triage; omitted here for
-- robustness across chains.
----------------------------------------------------------------
WITH emitted_standard AS (
  SELECT LOWER(contract_address) AS contract_address,
         MIN(date_day)            AS first_date,
         MAX(date_day)            AS last_date,
         COUNT(DISTINCT date_day) AS day_count,
         COUNT(*)                 AS transfer_count
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_TRANSFERS_STANDARD_8D737A18
  WHERE date_day >= DATEADD('year', -1, CURRENT_DATE)
  GROUP BY 1
),
legacy_meta AS (
  SELECT LOWER(contract_address) AS contract_address
  FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_CONTRACTS
),
nextgen_dim AS (
  SELECT LOWER(contract_address) AS contract_address
  FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
  WHERE chain = '<CHAIN_LOWER>'
    AND is_current = TRUE
    AND asset_class = 'stablecoin'
    AND contract_type = 'token'
)
SELECT e.contract_address, e.first_date, e.last_date, e.day_count, e.transfer_count
FROM emitted_standard e
LEFT JOIN legacy_meta lm USING (contract_address)
LEFT JOIN nextgen_dim ng USING (contract_address)
WHERE lm.contract_address IS NULL
  AND ng.contract_address IS NULL
ORDER BY e.transfer_count DESC
LIMIT 200;
