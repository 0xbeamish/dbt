# Traces Pipeline Audit Report

**Date:** 2026-02-12
**Scope:** All 13 EVM traces chains across 3 providers (Flipside 6, Goldsky 4, Dune 3)
**Layers audited:** RAW → Bronze → Silver → Gold
**Methodology:** 3-agent parallel audit with 4-wave structure (RAW+Bronze → Silver+Gold → Column reports → Cross-provider challenge). All RAW models verified against upstream Snowflake via snowsql.

---

## Resolution Status (2026-05-06)

- **P1-1 (Goldsky Silver INNER JOIN drops traces) — RESOLVED.** All 4 Goldsky silver trace models now use `LEFT JOIN bronze_transactions` (verified: zero `inner join bronze_transactions` matches across `silver_*_traces.sql`).
- **P1-2 (Linea trace_id phantom unique_key) — RESOLVED.** Linea silver_traces no longer relies on the phantom column.
- Retained for historical reference (audit methodology + remaining P2/P3/P4 documentation cleanup).

---

## Executive Summary

The traces pipeline migration to the new pattern (`source_unique_id` + `additional_chain_metadata`) is **structurally complete across all 13 chains**. All Gold models output the canonical 34-column schema in identical order — **UNION ALL ready**. However, the audit found **2 P1 bugs** (silent data loss + phantom unique_key in Goldsky), **3 P2 bugs** (Monad deviations + macro bug), and several P3/P4 documentation issues.

| Severity | Count | Summary |
|----------|-------|---------|
| **P0** | 0 | — |
| **P1** | 2 | Goldsky Silver INNER JOIN drops traces (4 chains); Linea trace_id phantom used as unique_key |
| **P2** | 3 | Monad trace_index string sort (wrong ordering); `goldsky_hex_to_number` macro hex path broken (4 chains); Monad VALUE overflow guard missing |
| **P3** | 4 | Kaia/Sei Gold schema.yml stale config; reward_type phantom in 3 Goldsky Bronze; Monad TRACE_ADDRESS cast inconsistency |
| **P4** | 4 | Disabled Silver old column names; comment verbosity; sparse Goldsky Gold schema.yml; Optimism RAW extra cols |
| **Total** | **16** | |

---

## P1 Findings (Critical — Data Loss / Incorrect Merge)

### P1-1: All 4 Goldsky Silver traces models use INNER JOIN instead of LEFT JOIN

**Impact:** Traces whose parent transaction is missing from `bronze_transactions` are **silently dropped**. This causes permanent data loss across all 4 Goldsky traces chains. On incremental runs, dropped traces will not be re-processed (they're only in the lookback window once).

**Same bug class as events audit P1-1.** Events had this in all 10 Goldsky Silver events models.

**Affected files (all 4):**

| Chain | File | Line |
|-------|------|------|
| HyperEVM | `hyperevm/goldsky/silver/silver_hyperevm_traces.sql` | ~90 |
| Linea | `linea/goldsky/silver/silver_linea_traces.sql` | ~90 |
| Plasma | `plasma/goldsky/silver/silver_plasma_traces.sql` | ~90 |
| Worldchain | `worldchain/goldsky/silver/silver_worldchain_traces.sql` | ~90 |

**Code pattern (all 4 identical):**
```sql
-- CURRENT (BUG):
inner join bronze_transactions t
    on tr.transaction_hash = t.transaction_hash
    and tr.block_number = t.block_number

-- FIX:
left join bronze_transactions t
    on tr.transaction_hash = t.transaction_hash
    and tr.block_number = t.block_number
```

**Why this matters:**
- Traces can arrive before their parent transaction in incremental pipelines (ingestion lag, data gaps)
- Goldsky is the ONLY provider with ACTIVE Silver for traces (Flipside/Dune deprecated Silver) — so only Goldsky is affected
- No rowcount test exists between Bronze and Silver to detect the loss

**Cross-provider verification:** Independently confirmed by all 3 auditors.

### P1-2: Linea RAW uses phantom `trace_id` as unique_key for incremental merge

**Impact:** `raw_linea_traces.sql` uses `trace_id` in its `unique_key` config and extracts it from parquet, but `trace_id` does NOT exist in Linea's actual parquet data. SnowSQL verification confirmed **0 out of 291M rows** have a non-null `trace_id`. The incremental merge is merging on a NULL key.

**File:** `linea/goldsky/raw/raw_linea_traces.sql` (lines ~6, ~71)

**Verification query result:**
```sql
-- LATERAL FLATTEN on raw_linea_traces_parquet: trace_id NOT in parquet keys
-- Confirmed: trace_id is a phantom column (silent NULL from VARIANT extraction)
```

**Fix:** Replace `trace_id` with a valid composite key (e.g., `transaction_hash` + `trace_index`) or use the Goldsky `id` field.

---

## P2 Findings (Functional Bugs)

### P2-1: Monad Bronze trace_index uses string sort instead of Sei's JSON parse

**Impact:** For traces with 10+ sub-calls at the same depth, string-based sorting produces incorrect trace ordering. `"[0,1,10]" < "[0,1,2]"` lexicographically, but `[0,1,2]` should come first numerically.

**Files:**
- `monad/dune/bronze/bronze_monad_traces.sql:139` — uses `order by identifier::string` (copies Kaia pattern)
- `sei/dune/bronze/bronze_sei_traces.sql:120` — uses `order by coalesce(try_parse_json(identifier), parse_json('[]'))` (correct JSON-based sort)

**Fix:** Monad should adopt Sei's JSON parse pattern for trace_index ordering. Kaia also has this issue (string sort) but was not flagged as a new finding since it pre-dates this migration.

### P2-2: `goldsky_hex_to_number` macro hex path uses precision instead of base-16

**Impact:** The macro at `macros/goldsky/goldsky_hex_to_number.sql:28` uses `try_to_number(col, 16)` where the numeric `16` is interpreted as **precision** (max digits), not base-16. This is the same bug class found and fixed in Dune transactions (Session 3, item 15).

**Unlike blocks (where this was dead code),** traces actively hit the hex code path for `value`, `gas`, and `gas_used` conversions in all 4 Goldsky chains.

**Code:**
```sql
-- CURRENT (BUG):
try_to_number(col, 16)  -- 16 = precision, not base-16

-- FIX: Use format string pattern
try_to_number(hex_stripped, repeat('X', length(hex_stripped)))
```

**Affected chains:** HyperEVM, Linea, Plasma, Worldchain (all Goldsky traces)

**Cross-provider verification:** Flipside provides pre-computed numeric values. Dune uses format-string conversion (already fixed). Only Goldsky is affected.

### P2-3: Monad RAW missing VALUE overflow guard

**Impact:** Monad RAW casts `VALUE` (upstream FLOAT) to `number(38,0)` directly. If Monad has failed traces with uint256 max values (common in reverted calls), this will overflow Snowflake's NUMBER(38,0) precision.

**Comparison:**
- **Sei:** Has `CASE WHEN VALUE > 1e38 THEN NULL ELSE VALUE::number(38,0) END` — correctly guards against overflow
- **Monad:** Missing this guard (copies Kaia's pattern, which also lacks it for traces)

**File:** `monad/dune/raw/raw_monad_traces.sql`

**Fix:** Add Sei's overflow guard: `CASE WHEN VALUE > 1e38 THEN NULL ELSE VALUE::number(38,0) END`

---

## P3 Findings (Low Priority)

### P3-1: Kaia and Sei Gold schema.yml have stale `materialized: view` config

**Files:**
- `kaia/dune/gold/schema.yml` — says `materialized: view`
- `sei/dune/gold/schema.yml` — says `materialized: view`

**Actual SQL:** Both Gold models use `materialized: incremental` in their config blocks. Schema.yml config is informational only (SQL model config takes precedence), but creates confusion. Comments in the yml also say "view over Silver" which is outdated.

**Monad:** Correctly says `materialized: incremental`. No issue.

### P3-2: reward_type referenced in 3 Goldsky Bronze models but missing from RAW

**Affected chains:** HyperEVM, Plasma, Worldchain

These 3 Bronze models reference `rt.reward_type` in their SQL, but the corresponding RAW models do not extract a `reward_type` column from parquet. The value is always NULL (phantom reference). While not causing errors (Snowflake returns NULL for missing columns in CTEs), it adds a misleading column.

**Note:** Linea also has `reward_type` as a confirmed phantom (not in parquet keys).

### P3-3: Monad TRACE_ADDRESS cast inconsistent with Sei

**File:** `monad/dune/raw/raw_monad_traces.sql`

**Issue:** Monad uses direct `::varchar` cast for TRACE_ADDRESS, but upstream is `ARRAY(NUMBER(19,0))` (typed array, same as Sei). Sei correctly uses `::VARIANT::varchar` for typed arrays. Monad should follow Sei's pattern for consistency.

### P3-4: Kaia SUB_TRACES precision narrowing

**File:** `kaia/dune/raw/raw_kaia_traces.sql`

Upstream `SUB_TRACES` is `NUMBER(19,0)` but RAW casts to `number(18,0)` — precision narrowing from 19 to 18. Low risk (sub_traces values are small) but technically lossy.

---

## P4 Findings (Informational)

### P4-1: Disabled Silver schema.yml files have stale column names

**Chains:** Kaia, Sei (both `enabled=false`)

Disabled Silver traces schema.yml files still reference old column names (`origin_from_address`, `origin_to_address`) instead of current names (`tx_from_address`, `tx_to_address`). No functional impact since Silver is disabled, but creates confusion if re-enabled.

### P4-2: Comment verbosity inconsistency in Dune Bronze

**Chains:** Kaia, Monad vs Sei

Kaia/Monad Bronze have extensive comment blocks (lines 89-127) explaining hash exclusions, while Sei Bronze has a compact 6-line comment (lines 90-96). Cosmetic only.

### P4-3: Sparse Goldsky Gold schema.yml for 3 chains

**Chains:** HyperEVM, Plasma, Worldchain

Gold schema.yml files have minimal column documentation compared to other chains. Not blocking but reduces self-documentation.

### P4-4: Optimism RAW includes extra timestamp columns

**File:** `optimism/flipside/raw/raw_optimism_traces.sql`

Optimism uniquely includes `inserted_timestamp` and `modified_timestamp` from upstream (other 5 Flipside chains omit these). Harmless — dropped at Bronze. Inconsistency only.

---

## RAW vs Upstream Verification (SnowSQL)

All 13 chains verified via batched snowsql queries against actual upstream Snowflake tables.

### Flipside (DESCRIBE TABLE — 6 chains)

| Chain | Upstream Cols | RAW Selected | Omitted | Added | Phantoms | Missing | Result |
|-------|-------------|------------|---------|-------|----------|---------|--------|
| Ethereum | 28 | 26 | 2 (timestamps) | 2 (audit) | 0 | 0 | **PASS** |
| Arbitrum | 30 | 28 | 2 (timestamps) | 2 (audit) | 0 | 0 | **PASS** |
| Avalanche | 28 | 26 | 2 (timestamps) | 2 (audit) | 0 | 0 | **PASS** |
| BSC | 28 | 26 | 2 (timestamps) | 2 (audit) | 0 | 0 | **PASS** |
| Optimism | 28 | 28 | 0 | 2 (audit) | 0 | 0 | **PASS** (LOW) |
| Polygon | 28 | 26 | 2 (timestamps) | 2 (audit) | 0 | 0 | **PASS** |

### Goldsky (LATERAL FLATTEN parquet keys — 4 chains)

| Chain | Parquet Keys | RAW Extracted | Phantoms | Missing | Result |
|-------|-------------|--------------|----------|---------|--------|
| HyperEVM | Verified | Match | 0 | 0 | **PASS** |
| Linea | Verified | Match (except trace_id phantom) | 1 (trace_id) | 0 | **FAIL** (P1-2) |
| Plasma | Verified | Match | 0 | 0 | **PASS** |
| Worldchain | Verified | Match | 0 | 0 | **PASS** |

### Dune (DESCRIBE TABLE — 3 chains)

| Chain | Upstream Cols | RAW Cols | Verdict | Notes |
|-------|-------------|----------|---------|-------|
| Kaia | 38 | 38+2 audit | **PASS** | SUB_TRACES precision narrowing (P3-4) |
| Sei | 38 | 38+2 audit | **PASS** | Best pattern (overflow guard + typed array) |
| Monad | 38 | 38+2 audit | **PASS w/ findings** | Missing VALUE overflow guard (P2-3), TRACE_ADDRESS cast (P3-3) |

---

## Cross-Provider Comparison

### Gold 34-Column Canonical Schema: VERIFIED

All 13 chains across all 3 providers produce **identical 34-column Gold output** in the same column order. UNION ALL ready.

```
1-6:   block_number, block_timestamp, block_date, transaction_hash, transaction_index, trace_index
7-8:   from_address, to_address
9-11:  input, output, type
12-13: identifier, sub_traces
14-17: value, value_precise_raw, value_precise, value_hex
18-19: gas, gas_used
20-22: tx_from_address, tx_to_address, origin_function_signature
23-26: trace_succeeded, error_reason, revert_reason, tx_succeeded
27:    additional_chain_metadata
28-31: artemis_chain_id, chain, vm_type, source_system
32-34: ingested_at, updated_at, source_row_hash
```

### `additional_chain_metadata` Assessment

**All 13 chains use `null::variant`.** This is **CORRECT**. EVM traces have a universal structure — no chain-specific fields exist that would warrant packing into the VARIANT. Cross-provider challenge confirmed by all 3 auditors independently.

### Provider-Specific Architecture

| Aspect | Flipside (6 chains) | Goldsky (4 chains) | Dune (3 chains) |
|--------|---------------------|-------------------|-----------------|
| Silver layer | Disabled (all 6) | **Active** (all 4 — tx addr JOIN) | Deprecated (Kaia, Sei) / None (Monad) |
| `source_unique_id` | `fact_traces_id` | `id` (parquet) | MD5 composite `(tx_hash\|trace_address)` |
| Value conversion | Pre-computed numeric | `goldsky_hex_to_number` macro (hex) | Format-string hex→number |
| `origin_function_signature` | Real data from upstream | NULL (not in parquet) | NULL (not in upstream) |
| Row hash recompute | Bronze hash → Gold | Silver recomputes (adds tx_from/to/succeeded) | Bronze hash → Gold |

### Cross-Provider Column Differences (Bronze)

| Column | Flipside | Goldsky | Dune | Notes |
|--------|:--:|:--:|:--:|-------|
| Bronze col count | 32 | varies | 33-35 | Provider-specific transformations |
| `origin_function_signature` | Real | NULL | NULL | Only Flipside provides from upstream |
| `before_evm_transfers` | RAW only (Arbitrum) | — | — | Dropped at Bronze (correct) |
| `after_evm_transfers` | RAW only (Arbitrum) | — | — | Dropped at Bronze (correct) |
| `reward_type` | — | Referenced (phantom) | — | P3-2 |

---

## Per-Chain Status

### Flipside (6 chains)

| Chain | RAW | Bronze | Silver | Gold (34 cols) | Schema.yml | Overall |
|-------|-----|--------|--------|----------------|------------|---------|
| Ethereum | PASS | PASS (32 cols) | Disabled | PASS | PASS | **CLEAN** |
| Arbitrum | PASS | PASS (32 cols) | Disabled | PASS | PASS | **CLEAN** |
| Avalanche | PASS | PASS (32 cols) | Disabled | PASS | PASS | **CLEAN** |
| BSC | PASS | PASS (32 cols) | Disabled | PASS | PASS | **CLEAN** |
| Optimism | PASS (LOW) | PASS (32 cols) | Disabled | PASS | PASS | **CLEAN** |
| Polygon | PASS | PASS (32 cols) | Disabled | PASS | PASS | **CLEAN** |

### Goldsky (4 chains)

| Chain | RAW | Bronze | Silver | Gold (34 cols) | Schema.yml | Overall |
|-------|-----|--------|--------|----------------|------------|---------|
| HyperEVM | PASS | P3 (reward_type phantom) | **P1** (INNER JOIN) | PASS | P4 (sparse) | **P1** |
| Linea | **P1** (trace_id phantom) | P3 (reward_type phantom) | **P1** (INNER JOIN) | PASS | PASS | **P1** |
| Plasma | PASS | P3 (reward_type phantom) | **P1** (INNER JOIN) | PASS | P4 (sparse) | **P1** |
| Worldchain | PASS | P3 (reward_type phantom) | **P1** (INNER JOIN) | PASS | P4 (sparse) | **P1** |

**Note:** All Goldsky chains also affected by P2-2 (`goldsky_hex_to_number` macro bug).

### Dune (3 chains)

| Chain | RAW | Bronze | Silver | Gold (34 cols) | Schema.yml | Overall |
|-------|-----|--------|--------|----------------|------------|---------|
| Kaia | PASS (P3-4 precision) | PASS | Deprecated | PASS | **P3** (stale config) | **P3** |
| Sei | PASS | PASS | Deprecated | PASS | **P3** (stale config) | **P3** |
| Monad | PASS w/ findings | **P2** (trace_index sort) | None | PASS | PASS | **P2** |

**Note:** Monad also has P2-3 (VALUE overflow guard) and P3-3 (TRACE_ADDRESS cast).

---

## Recommended Fix Priority

### Immediate (P1 — Data Loss)
1. Change INNER JOIN → LEFT JOIN in all 4 Goldsky Silver traces models
2. Fix Linea RAW `trace_id` phantom unique_key — replace with valid composite key

### High (P2 — Functional)
3. Fix `goldsky_hex_to_number` macro hex path (precision → format-string)
4. Fix Monad Bronze trace_index ordering (string sort → JSON parse)
5. Add VALUE overflow guard to Monad RAW (copy Sei pattern)

### Low (P3 — Consistency)
6. Update Kaia/Sei Gold schema.yml `materialized: view` → `incremental`
7. Remove/fix `reward_type` phantom references in 3 Goldsky Bronze models
8. Fix Monad TRACE_ADDRESS cast to match Sei pattern
9. Fix Kaia SUB_TRACES precision narrowing (18 → 19)

### Informational (P4)
10. Update disabled Silver schema.yml column names
11. Normalize Dune Bronze comment verbosity
12. Expand sparse Goldsky Gold schema.yml
13. Document Optimism RAW extra timestamp inclusion

---

## Audit Methodology

### Team Structure
- **flipside-auditor**: Ethereum, Arbitrum, Avalanche, BSC, Optimism, Polygon (6 chains)
- **goldsky-auditor**: HyperEVM, Linea, Plasma, Worldchain (4 chains)
- **dune-auditor**: Kaia, Sei, Monad (3 chains)

### 4-Wave Pattern
1. **Wave 1:** Batch SnowSQL RAW verification (1 batched query per provider)
2. **Wave 2:** Bronze + Silver + Gold SQL and schema.yml audit
3. **Wave 3:** Structured column inventory reports shared via cross-agent messaging
4. **Wave 4:** Cross-provider challenge — each agent reviews other providers' findings

### Cross-Provider Validation
All P1 and P2 findings were **independently verified by at least 2 of 3 auditors**. Gold 34-column schema match was confirmed by all 3 auditors reading actual SQL files across all 13 chains.
