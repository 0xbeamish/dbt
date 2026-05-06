# Events Pipeline Audit Report

**Date:** 2026-02-12
**Scope:** All 19 EVM events chains across 3 providers (Flipside 6, Goldsky 10, Dune 3)
**Layers audited:** RAW → Bronze → Silver → Gold → Stacking (fact_evm_events.sql)
**Methodology:** 3-agent parallel audit with structured cross-provider challenge round

---

## Resolution Status (2026-05-06)

- **P1-1 (Goldsky Silver INNER JOIN drops events) — RESOLVED.** All 10 Goldsky silver event models now use `LEFT JOIN bronze_transactions` (verified: zero `inner join bronze_transactions` matches across `silver_*_events.sql`).
- **P2 stacking-model bugs — RESOLVED.** `fact_evm_events.sql` was refactored to use `{{ gold_columns('evm', 'events') }}` and `{{ build_evm_union_all_sql(...) }}` macros; the explicit override-column references (lines 82-84 in the audit) no longer exist (verified: zero matches for `has_override` / `override_event_type` / `override_decoded_log` in the file).
- Retained for historical reference (audit methodology + remaining P3/P4 documentation cleanup that is out of scope for the audit follow-up).

---

## Executive Summary

The events pipeline migration to the new pattern (source_unique_id + additional_chain_metadata, no override columns) is **structurally complete across all 19 chains**. All SQL files correctly implement the new pattern. However, the audit found **1 critical P1 bug** (silent data loss in Goldsky Silver), **3 P2 bugs** (stacking model will fail at compile/runtime), and several P3/P4 documentation issues.

| Severity | Count | Summary |
|----------|-------|---------|
| **P0** | 0 | — |
| **P1** | 1 | Goldsky Silver INNER JOIN drops events (all 10 chains) |
| **P2** | 3 | Stacking model: references 3 non-existent columns (hard compile failure), missing additional_chain_metadata (data loss), column order misalignment (2 chains) |
| **P3** | 7 | Schema.yml stale overrides, Story RAW dead-weight cols, HyperEVM missing config |
| **P4** | 8 | Column order cosmetics, schema.yml documentation gaps |
| **Total** | **19** | |

---

## P1 Findings (Critical — Data Loss)

### P1-1: All 10 Goldsky Silver events models use INNER JOIN instead of LEFT JOIN

**Impact:** Events whose parent transaction is missing from bronze_transactions are **silently dropped**. This causes permanent data loss across all 10 Goldsky chains.

**Affected files (all 10):**

| Chain | File | Line |
|-------|------|------|
| Abstract | `abstract/goldsky/silver/silver_abstract_events.sql` | 83 |
| Berachain | `berachain/goldsky/silver/silver_berachain_events.sql` | 83 |
| HyperEVM | `hyperevm/goldsky/silver/silver_hyperevm_events.sql` | 164 |
| Linea | `linea/goldsky/silver/silver_linea_events.sql` | 83 |
| Plasma | `plasma/goldsky/silver/silver_plasma_events.sql` | 83 |
| Soneium | `soneium/goldsky/silver/silver_soneium_events.sql` | 83 |
| Story | `story/goldsky/silver/silver_story_events.sql` | 83 |
| Tempo | `tempo/goldsky/silver/silver_tempo_events.sql` | 112 |
| Unichain | `unichain/goldsky/silver/silver_unichain_events.sql` | 74 |
| Worldchain | `worldchain/goldsky/silver/silver_worldchain_events.sql` | 83 |

**Code pattern (all 10 identical):**
```sql
-- CURRENT (BUG):
inner join bronze_transactions t
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number

-- FIX:
left join bronze_transactions t
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

**Why this matters:**
- Events can arrive before their parent transaction in incremental pipelines
- If bronze_events has a record but bronze_transactions doesn't (ingestion lag, data gaps), the event is permanently lost
- On the next incremental run, those events won't be re-processed (they're only in the lookback window once)
- The session_context.md design specification says "verify LEFT JOIN" — confirming LEFT JOIN was the intended design

**Note:** Tempo Silver also has a LEFT JOIN to bronze_tempo_tip20_transfers for TIP-20 enrichment — that join is correctly LEFT JOIN. Only the transactions join is INNER.

**Note:** This is Goldsky-specific. Flipside and Dune skip Silver entirely (events → Bronze → Gold) except Optimism Silver which uses UNION ALL (no JOIN risk).

---

## P2 Findings (Stacking Model Bugs)

### P2-1: fact_evm_events.sql references 3 removed override columns (lines 82-84) — HARD COMPILE FAILURE

**File:** `nextgen_dbt/models/chains/evm/all/fact_evm_events.sql`

```sql
-- Lines 82-84 (STALE — these columns no longer exist in any Gold model):
has_override,  -- Boolean flag: true when override_decoded_log is populated
override_event_type,  -- Type of override (e.g., 'genesis_transfer', 'tip20_transfer')
override_decoded_log,  -- Pre-computed decoded log (bypasses UDF when has_override is true)
```

**Impact:** The `build_evm_union_all_sql` macro generates `SELECT *` from each Gold model (line 149). Since no Gold model outputs these 3 columns, the `unified_events` CTE will not have them. The outer SELECT will **fail at runtime with "invalid identifier"** — the stacking model cannot currently run against any migrated Gold model. This is a hard failure (not silent corruption), which is detectable but blocks deployment.

### P2-2: fact_evm_events.sql missing additional_chain_metadata — DATA LOSS

**File:** `nextgen_dbt/models/chains/evm/all/fact_evm_events.sql`

All 19 Gold models output `additional_chain_metadata` (variant), but the stacking model's SELECT list does not include it. This column carries decoded_event_data for Optimism genesis transfers and Tempo TIP-20 events. Even after removing the stale override columns (P2-1), if `additional_chain_metadata` is not added, this metadata will be silently dropped by the stacking model.

**Note:** The stacking model also has `tx_to_address` (line 85) before `tx_from_address` (line 86), which is reversed from the canonical Gold order. This is cosmetic since the SELECT uses named columns, not positional.

### P2-3: Column order misalignment for positional UNION ALL (2 chains)

The `build_evm_union_all_sql` macro uses `SELECT *` which produces positional UNION ALL. Two Gold models have non-canonical column ordering in positions 20-23:

| Chain | Canonical (17/19) | Non-canonical |
|-------|-------------------|---------------|
| Optimism (Flipside) | additional_chain_metadata, artemis_chain_id, chain, vm_type | artemis_chain_id, chain, vm_type, additional_chain_metadata |
| Worldchain (Goldsky) | additional_chain_metadata, artemis_chain_id, chain, vm_type | artemis_chain_id, chain, vm_type, additional_chain_metadata |

**Impact:** When these 2 chains are added to the stacking model, their rows would have columns 20-23 misaligned, causing data to appear in the wrong columns.

**Fix for P2-1 + P2-2:** Replace lines 82-84 with:
```sql
additional_chain_metadata,  -- Chain-specific metadata (Optimism genesis decoded_event_data, Tempo TIP-20)
```

**Fix for P2-3:** Standardize column ordering in gold_optimism_events.sql and gold_worldchain_events.sql to match the canonical order (additional_chain_metadata before artemis_chain_id).

---

## P3 Findings (Operational)

### P3-1: Schema.yml stale override columns (multiple files)

Override columns (`has_override`, `override_event_type`, `override_decoded_log`) were removed from SQL in Session 11 (commit `7caf42780`) but schema.yml files still document them.

| Provider | File | Layer |
|----------|------|-------|
| Flipside | `ethereum/flipside/bronze/schema.yml` | Bronze |
| Flipside | `arbitrum/flipside/bronze/schema.yml` | Bronze |
| Flipside | `optimism/flipside/bronze/schema.yml` | Bronze |
| Dune | `kaia/dune/bronze/schema.yml` L324-336 | Bronze |
| Dune | `kaia/dune/gold/schema.yml` L340-351 | Gold |

### P3-2: Story RAW dead-weight NULL Snowpipe columns

**File:** `story/goldsky/raw/raw_story_events.sql` lines 49-50
```sql
null::varchar as filename_snowpipe,
null::timestamp_ntz as load_timestamp_utc_snowpipe
```
These are always NULL because Story's landing table doesn't have Snowpipe metadata. Plasma RAW has real Snowpipe columns; Story should either get real ones or remove the NULLs.

### P3-3: HyperEVM RAW events missing merge_exclude_columns config

**File:** `hyperevm/goldsky/raw/raw_hyperevm_events.sql` (config block)

All other Goldsky RAW events models have `merge_exclude_columns` but HyperEVM RAW is missing it. On merge, `ingested_at` could be overwritten (losing original ingestion timestamp).

---

## P4 Findings (Cosmetic / Documentation)

### P4-1: Goldsky schema.yml stale override columns (2 files)
- `abstract/goldsky/bronze/schema.yml` — has_override, override_event_type, override_decoded_log
- `story/goldsky/bronze/schema.yml` — same 3 columns

### P4-2: Goldsky schema.yml minimal stubs (2 files)
- `plasma/goldsky/bronze/schema.yml` — only 2 columns documented vs 24 in SQL
- `soneium/goldsky/bronze/schema.yml` — same

### P4-3: Dune RAW schema.yml uses Bronze-style column names (2 files)
- `kaia/dune/raw/schema.yml` L186-254 — uses lowercase Bronze names, not actual RAW uppercase Dune names
- `sei/dune/raw/schema.yml` L180-248 — same

### P4-4: Tempo Bronze column ordering inconsistency
**File:** `tempo/goldsky/bronze/bronze_tempo_events.sql` L71-78
source_unique_id and additional_chain_metadata appear BEFORE artemis_chain_id/chain/vm_type (reversed from other 9 Goldsky chains). No functional impact at Bronze.

### P4-5: Worldchain Silver column ordering inconsistency
**File:** `worldchain/goldsky/silver/silver_worldchain_events.sql` L69-73
artemis_chain_id/chain/vm_type appear BEFORE source_unique_id/additional_chain_metadata (reversed from other 9 Goldsky chains). Propagates to Gold (see P2-3).

### P4-6: Optimism Gold column ordering inconsistency
**File:** `optimism/flipside/gold/gold_optimism_events.sql`
additional_chain_metadata appears after vm_type instead of before artemis_chain_id. Propagates to stacking (see P2-3).

---

## Cross-Provider Schema Summary

### Gold Layer (all 19 chains produce 27 columns)

```
 1. block_number (number)
 2. block_timestamp (timestamp_ntz)
 3. block_date (date)
 4. transaction_hash (varchar)
 5. transaction_index (number)
 6. event_index (number)
 7. contract_address (varchar)
 8. topics (variant)
 9. topic_0 (varchar)
10. topic_1 (varchar)
11. topic_2 (varchar)
12. topic_3 (varchar)
13. data (varchar)
14. event_removed (boolean)
15. origin_function_signature (varchar)  -- Flipside: has data; Goldsky/Dune: always NULL
16. tx_succeeded (boolean)              -- Flipside: has data; Goldsky/Dune: always NULL
17. topic_data (varchar)
18. tx_from_address (varchar)
19. tx_to_address (varchar)
20. additional_chain_metadata (variant)  -- Optimism/Tempo: decoded_event_data; others: NULL
21. artemis_chain_id (varchar)
22. chain (varchar)
23. vm_type (varchar)
24. source_system (varchar)
25. ingested_at (timestamp_ntz)
26. updated_at (timestamp_ntz)
27. source_row_hash (varchar)
```

### Pipeline Architecture Summary

| Provider | Chains | Silver Status | Gold Source | tx_from/tx_to Source |
|----------|--------|---------------|------------|---------------------|
| Flipside | 6 | 5 disabled, 1 active (Optimism genesis UNION) | 5 Bronze direct, 1 Silver | RAW (Flipside provides) |
| Goldsky | 10 | All 10 active (tx address JOIN) | All Silver | Silver JOIN to bronze_transactions |
| Dune | 3 | 2 disabled, 1 N/A (Monad has no Silver) | All Bronze direct | RAW (Dune provides) |

### Migration Pattern Compliance

| Check | Flipside (6) | Goldsky (10) | Dune (3) | Total |
|-------|-------------|-------------|---------|-------|
| source_unique_id in Bronze | 6/6 PASS | 10/10 PASS | 3/3 PASS | 19/19 |
| additional_chain_metadata in Bronze | 6/6 PASS | 10/10 PASS | 3/3 PASS | 19/19 |
| Override columns removed from SQL | 6/6 PASS | 10/10 PASS | 3/3 PASS | 19/19 |
| source_unique_id dropped in Gold | 6/6 PASS | 10/10 PASS | 3/3 PASS | 19/19 |
| additional_chain_metadata in Gold | 6/6 PASS | 10/10 PASS | 3/3 PASS | 19/19 |

---

## Fixes Applied

### P1-1: Goldsky Silver INNER JOIN — KEPT AS-IS + TODO ADDED
**Decision:** INNER JOIN was intentionally prescribed in GOLDSKY_CHAIN_MIGRATION_GUIDE.md, ADD_NEW_GOLDSKY_CHAIN.md, and DUNE_CHAIN_MIGRATION_GUIDE.md. It serves as an implicit data quality filter. Decision: keep INNER JOIN but add TODO comments for future evaluation.
**Status:** TODO comments added to all 10 Goldsky Silver events files.

### P2-1 + P2-2: Stacking model (fact_evm_events.sql) — NOT FIXED (out of scope)
**Decision:** User excluded fact_evm_events.sql from changes. Will be fixed separately.

### P2-3: Column ordering in Optimism Gold + Worldchain Gold/Silver — FIXED
**Files modified (4):**
- `optimism/flipside/gold/gold_optimism_events.sql` — moved `additional_chain_metadata` before `artemis_chain_id, chain, vm_type`
- `worldchain/goldsky/gold/gold_worldchain_events.sql` — same reordering
- `worldchain/goldsky/silver/silver_worldchain_events.sql` — moved `source_unique_id, additional_chain_metadata` before `artemis_chain_id, chain, vm_type`
- `optimism/flipside/silver/silver_optimism_events.sql` — moved `additional_chain_metadata` before `artemis_chain_id, chain, vm_type`

### P3-1: Schema.yml stale override columns — FIXED
**Files modified (16):** Removed `has_override`, `override_event_type`, `override_decoded_log` from all schema.yml files across Flipside (8 files), Goldsky (6 files), and Dune (2 files).

### P3-2: Story RAW dead-weight NULL Snowpipe columns — FIXED
**File:** `story/goldsky/raw/raw_story_events.sql` — removed `filename_snowpipe` and `load_timestamp_utc_snowpipe` (always NULL).

### P3-3: HyperEVM RAW missing merge_exclude_columns — FIXED
**File:** `hyperevm/goldsky/raw/raw_hyperevm_events.sql` — added `merge_exclude_columns=["transaction_hash", "log_index", "ingested_at"]` to config.

### P4-1: Goldsky schema.yml stale override columns — FIXED (included in P3-1 batch)

### P4-2: Plasma and Soneium bronze schema.yml minimal stubs — FIXED
**Files modified (2):**
- `plasma/goldsky/bronze/schema.yml` — expanded from 2 columns to full 26-column documentation
- `soneium/goldsky/bronze/schema.yml` — expanded from 2 columns to full 26-column documentation

### P4-3: Kaia and Sei RAW schema.yml wrong column names — FIXED
**Files modified (2):**
- `kaia/dune/raw/schema.yml` — replaced Bronze-style column names with actual RAW SQL output names (BLOCK_TIME, TOPIC0_HEX, TX_HASH_HEX, INDEX, etc.). Also fixed unique_key to match SQL (`["TX_HASH_HEX", "INDEX"]`).
- `sei/dune/raw/schema.yml` — same corrections

### P4-4: Tempo Bronze column ordering — FIXED
**File:** `tempo/goldsky/bronze/bronze_tempo_events.sql` — reordered `source_unique_id, additional_chain_metadata` to after `artemis_chain_id, chain, vm_type` (matching canonical order).

### P4-5 + P4-6: Worldchain Silver + Optimism Gold ordering — FIXED (included in P2-3)

---

## Remaining Open Items

| Issue | Status | Reason |
|-------|--------|--------|
| **P2-1** | Open | fact_evm_events.sql excluded from scope — stale override column references will cause compile failure |
| **P2-2** | Open | fact_evm_events.sql excluded from scope — missing additional_chain_metadata |

---

## Diagnostic Queries

### Assess P1 data loss (run per Goldsky chain)

```sql
-- Count events in Bronze that are NOT in Silver (dropped by INNER JOIN)
-- Replace <chain> with each Goldsky chain name
SELECT COUNT(*) as orphaned_events
FROM BRONZE.<CHAIN>.FACT_EVENTS b
LEFT JOIN SILVER.<CHAIN>.FACT_EVENTS s
  ON b.transaction_hash = s.transaction_hash
  AND b.event_index = s.event_index
WHERE s.transaction_hash IS NULL
  AND b.block_date >= DATEADD(day, -30, CURRENT_DATE)
LIMIT 1;
```

### Verify stacking model column compatibility

```sql
-- Check column names and positions for all Gold events tables
-- Should return identical column lists
SELECT 'ethereum' as chain, ordinal_position, column_name, data_type
FROM GOLD.ETHEREUM.INFORMATION_SCHEMA.COLUMNS WHERE table_name = 'FACT_EVENTS'
UNION ALL
SELECT 'abstract', ordinal_position, column_name, data_type
FROM GOLD.ABSTRACT.INFORMATION_SCHEMA.COLUMNS WHERE table_name = 'FACT_EVENTS'
ORDER BY chain, ordinal_position
LIMIT 200;
```

---

## Audit Methodology

- **Wave 1:** RAW + Bronze audit per provider (3 parallel agents)
- **Wave 2:** Silver + Gold audit per provider (3 parallel agents)
- **Wave 3A:** Structured schema reports (machine-diffable format, 3 parallel)
- **Wave 3B:** Cross-provider challenge round (mechanical column-by-column diff, 3 parallel)
- **Wave 4:** Reconciliation and final report (team-lead synthesis)

All SQL files across all 19 chains were read line-by-line. Upstream schemas verified via consolidated Snowflake queries (1 per provider). Cross-provider discrepancies identified through mechanical comparison of structured reports.
