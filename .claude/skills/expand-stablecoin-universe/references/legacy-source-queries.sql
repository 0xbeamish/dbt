-- Legacy-source queries for the expand-stablecoin-universe skill.
-- Parameterized by the symbol <CHAIN_UPPER>. Replace per invocation
-- (e.g. <CHAIN_UPPER> -> ETHEREUM, ARBITRUM, POLYGON, etc.).
--
-- All queries are read-only against PC_DBT_DB.PROD. They mirror the legacy
-- authority sources the skill translates into nextgen crosswalk rows.
--
-- Per CLAUDE.md "Query Discipline": every query includes a LIMIT or is
-- naturally bounded.

----------------------------------------------------------------
-- Query 1 — TABLES_EXIST guard
-- Tells the skill which of the three legacy authority tables actually
-- exist for the chain. Skill branches based on this output.
----------------------------------------------------------------
SELECT table_name
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD'
  AND table_name IN (
    'FACT_<CHAIN_UPPER>_STABLECOIN_CONTRACTS',
    'FACT_<CHAIN_UPPER>_STABLECOIN_PREMINT_ADDRESSES',
    'FACT_<CHAIN_UPPER>_STABLECOIN_BRIDGE_ADDRESSES'
  )
LIMIT 10;


----------------------------------------------------------------
-- Query 2 — Legacy stablecoin contracts
-- Anchors the universe (which tokens to track). Maps to
-- protocol_contracts_seed.csv rows with contract_type='token',
-- asset_class='stablecoin'.
--
-- Schema varies slightly by chain — most legacy *_stablecoin_contracts
-- tables expose contract_address + symbol; some carry name + decimals.
-- Use SELECT * + INFORMATION_SCHEMA introspection to discover columns
-- per chain if the canonical (address, symbol) shape isn't present.
----------------------------------------------------------------
SELECT
  LOWER(contract_address) AS contract_address,
  -- The next two are best-effort; not all chains expose them in
  -- this exact column name. The skill should fall back to
  -- empty string when missing and flag for review.
  COALESCE(token_symbol, symbol, '')                AS token_symbol,
  COALESCE(token_name,   name,   '')                AS token_name
FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_CONTRACTS
LIMIT 1000;


----------------------------------------------------------------
-- Query 3 — Legacy premint addresses
-- Two-column shape across all chains: (contract_address, premint_address)
-- where contract_address is the stablecoin and premint_address is the holder.
--
-- Maps to:
--   protocol_contracts_seed.csv row for premint_address with
--     contract_type='premint'
--   protocol_contracts_token_relationships_seed.csv row with
--     contract_address=premint_address, linked_token_address=contract_address,
--     relationship_type='token_issuer_held'
----------------------------------------------------------------
SELECT
  LOWER(contract_address) AS stablecoin_contract,
  LOWER(premint_address)  AS holder_address
FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_PREMINT_ADDRESSES
LIMIT 10000;


----------------------------------------------------------------
-- Query 4 — Legacy bridge addresses
-- Same two-column shape as premint. Currently only present for
-- ethereum, arbitrum, tron (per find against models/staging/).
-- Maps to protocol_contracts (contract_type='bridge') + crosswalk
-- (relationship_type='token_bridge_lock').
----------------------------------------------------------------
SELECT
  LOWER(contract_address) AS stablecoin_contract,
  LOWER(premint_address)  AS holder_address  -- legacy uses `premint_address` column name in both tables
FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_BRIDGE_ADDRESSES
LIMIT 10000;


----------------------------------------------------------------
-- Query 5 — Current nextgen coverage for this chain
-- Used by Phase 1 (snapshot current state) and Phase 4 (dedupe).
-- All three sub-queries are bounded by chain filter; safe to run
-- without explicit LIMIT (chain rows are <<10K).
----------------------------------------------------------------
-- 5a. Stablecoin token rows already in nextgen
--     Canonical FQN: GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
--     (NOT PC_DBT_DB.PROD.GOLD_PROTOCOL_CONTRACTS — that FQN does not exist.)
SELECT
  LOWER(contract_address) AS contract_address,
  protocol_code,
  token_symbol,
  is_current
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
WHERE chain = LOWER('<CHAIN_UPPER>')
  AND asset_class = 'stablecoin'
  AND contract_type = 'token'
  AND is_current = TRUE
LIMIT 5000;

-- 5b. Exclusion-eligible rows already in nextgen (across all asset classes).
--     The 4-category contract_type filter mirrors the live _scrubbed exclusion
--     umbrella per nextgen_dbt/documentation/metrics/flavors/scrubbed.md.
--     Values like 'wrapper'/'pegkeeper'/'psm' from the unified design doc's
--     wider list are descriptively valid but not exclusion-driving today —
--     see references/relationship-type-mapping.md "Discrepancy note".
SELECT
  LOWER(contract_address) AS contract_address,
  contract_type,
  protocol_code
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
WHERE chain = LOWER('<CHAIN_UPPER>')
  AND contract_type IN ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')
  AND is_current = TRUE
LIMIT 5000;

-- 5c. Crosswalk rows already present for this chain.
--     Canonical FQN: GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS_TOKEN_RELATIONSHIPS.
--     There is also an analyst-facing pre-joined view
--     GOLD.PROTOCOLS_METADATA.VW_PROTOCOL_CONTRACTS_TOKEN_RELATIONSHIPS_ENRICHED
--     (per protocol_contracts_unified_design.md §1 Phase 1 deliverable).
--     For dedupe checks the base table is fine.
SELECT
  LOWER(contract_address)         AS contract_address,
  LOWER(linked_chain)             AS linked_chain,
  LOWER(linked_token_address)     AS linked_token_address,
  relationship_type,
  source_identifier,
  active_from,
  active_to
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS_TOKEN_RELATIONSHIPS
WHERE chain = LOWER('<CHAIN_UPPER>')
  AND (active_to IS NULL OR active_to > CURRENT_DATE)
LIMIT 5000;


----------------------------------------------------------------
-- Query 6 — Optional join helper: legacy premint+stablecoin context
-- Convenience join: premint addresses with their stablecoin's symbol
-- + protocol_code already in nextgen. Powers the protocol_code resolution
-- ladder step 2 (inherit from linked stablecoin).
----------------------------------------------------------------
SELECT
  LOWER(p.premint_address)   AS holder_address,
  LOWER(p.contract_address)  AS stablecoin_contract,
  pc.protocol_code           AS linked_protocol_code,
  pc.token_symbol            AS linked_token_symbol
FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_PREMINT_ADDRESSES p
LEFT JOIN GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS pc
  ON pc.chain = LOWER('<CHAIN_UPPER>')
  AND LOWER(pc.contract_address) = LOWER(p.contract_address)
  AND pc.is_current = TRUE
  AND pc.contract_type = 'token'
LIMIT 10000;


----------------------------------------------------------------
-- Query 6.5 — Per-contract date-grain coverage (issue #5199)
-- Returns (contract_address, first_observed_date, last_observed_date, row_count)
-- for each stablecoin on a chain, from the labels-enriched legacy metrics table.
--
-- Feeds Phase 6 inventory doc — replaces hand-curated "first seen" / "last seen"
-- placeholders with empirically-observed activity windows.
--
-- Schema note: the relevant table lives at
--   PC_DBT_DB.RESULTS.EZ_METRICS_BY_DIMENSION.EZ_<CHAIN>_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS
-- NOT PC_DBT_DB.PROD. Don't get tripped up by the schema difference.
--
-- For chains where this table doesn't exist (rare; usually pre-onboarding or
-- post-deprecation), the query errors. Phase 6 falls back to silence on those
-- chains — date columns are informational, not load-bearing.
----------------------------------------------------------------
SELECT
  LOWER(contract_address) AS contract_address,
  MIN(date)               AS first_observed_date,
  MAX(date)               AS last_observed_date,
  COUNT(*)                AS row_count
FROM PC_DBT_DB.RESULTS.EZ_METRICS_BY_DIMENSION.EZ_<CHAIN_UPPER>_STABLECOIN_METRICS_BY_ADDRESS_WITH_LABELS
GROUP BY 1
LIMIT 1000;


----------------------------------------------------------------
-- Query 7 — Address overlap detection
-- Surfaces holders that appear in BOTH legacy premint AND bridge tables.
-- Such addresses are ambiguous per relationship-type-mapping.md and
-- must be flagged for analyst arbitration.
----------------------------------------------------------------
SELECT
  LOWER(p.premint_address) AS holder_address,
  COUNT(DISTINCT 'premint') AS in_premint,
  COUNT(DISTINCT 'bridge')  AS in_bridge
FROM PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_PREMINT_ADDRESSES p
INNER JOIN PC_DBT_DB.PROD.FACT_<CHAIN_UPPER>_STABLECOIN_BRIDGE_ADDRESSES b
  ON LOWER(b.premint_address) = LOWER(p.premint_address)
GROUP BY 1
LIMIT 1000;
