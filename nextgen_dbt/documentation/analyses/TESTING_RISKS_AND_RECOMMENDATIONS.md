# Testing Risks and Recommendations

**Date:** 2026-03-01
**Context:** Analysis prompted by Arbitrum traces `gold_traces_rowcount_matches_upstream` test failure (38.5B row difference, 438s runtime, integer overflow in dbt logging). Investigation expanded to a full audit of nextgen test patterns across all chains.

**Related PRs:**
- #3193 — Remove Ink `raw_traces_unique_pk` test (4-hour runtime caused auth token expiry)
- #3194 — Remove 70 redundant uniqueness tests from RAW and Silver layers

> **2026-05-11 update — project-wide test warehouse default**
>
> Tests in `artemis_nextgen` now default to `NEXTGEN_TESTING_MEDIUM` via `tests: +snowflake_warehouse:` in `nextgen_dbt/dbt_project.yml` (was: profile fallback to `SMALL`). Where this doc says a test was "downgraded to SMALL" (e.g. Resolution sections below), that wording is historical — those tests now resolve to `NEXTGEN_TESTING_MEDIUM` unless they carry an explicit per-test override. Per-test overrides for heavy chain-table parity tests still win. See `nextgen_dbt/CLAUDE.md` "Tests on Chain Tables" for the current convention. Triggered by the 2026-05-10/11 chain-job timeouts (Solana, BSC, Polygon, Worldchain) where 93.7% of test wall time queued behind `SMALL`'s 8-slot concurrency cap.

---

## Table of Contents

1. [Risk 1: `equal_rowcount` on Large Tables](#risk-1-equal_rowcount-on-large-tables)
2. [Risk 2: Redundant Uniqueness Tests (Resolved)](#risk-2-redundant-uniqueness-tests-resolved)
3. [Risk 3: Tests on Disabled Models (Dead Code)](#risk-3-tests-on-disabled-models-dead-code)
4. [Risk 4: `compare_to_legacy` Test Lifecycle](#risk-4-compare_to_legacy-test-lifecycle)
5. [Risk 5: No Warn-Severity Tests on Chain Models](#risk-5-no-warn-severity-tests-on-chain-models)
6. [Inventory of Custom Test Macros](#inventory-of-custom-test-macros)
7. [Full Test Count by Type](#full-test-count-by-type)

---

## Risk 1: `equal_rowcount` on Large Tables

### What It Is

`dbt_utils.equal_rowcount` compares `COUNT(*)` between two tables. It is used at every layer boundary:
- **Bronze vs RAW** (Goldsky/Dune chains)
- **Bronze vs upstream** (Flipside chains)
- **Gold vs Bronze/Silver**

There are **~60 `equal_rowcount` tests** across 28 schema files and all **28 chains** (was 178 tests across 21 chains when this analysis was written; many have been removed or consolidated).

### The Problem

These tests perform **full table scans** (`COUNT(*)`) on both the model and the comparison model. On large tables, this is expensive:

| Chain | Fact Type | Approximate Row Count | Test Runtime |
|-------|-----------|----------------------|--------------|
| Arbitrum | traces | ~137B (Gold) | 438s (7+ min) |
| Ethereum | traces | ~15.6B | Unknown (likely similar) |
| BSC | traces | ~10B+ | Unknown |
| Polygon | traces | ~5B+ | Unknown |
| Ink | traces | ~10.9B (RAW) | Test removed (was 14,179s on unique test) |

### Observed Failures

**Arbitrum traces (2026-02-28):** The Gold table had stale pre-migration data. After a proper Gold build ran, it merged 137M new rows into the existing stale table, producing a total that didn't match Bronze. The test correctly detected the mismatch but:

1. **The failure count (38,567,011,408) overflowed dbt's integer parser**, producing:
   ```
   [LogTestResult]: Unable to parse logging event dictionary.
   Failed to parse num_failures field: Value out of range: 38567011408.
   ```
2. The test took **438 seconds** (7+ minutes) just to count rows in both tables.
3. The pipeline was marked as failed despite all 16 models succeeding.

### Why This Is Risky

- **Auth token expiry:** Snowflake OAuth tokens expire after ~4 hours. If multiple large `equal_rowcount` tests stack up in a pipeline, cumulative runtime can exceed this window.
- **Integer overflow:** dbt cannot log or report failures where the difference exceeds ~2.1B rows (int32 max). The test "works" but its output is unparseable.
- **False positives after full refresh:** Any Gold `--full-refresh` that runs without also refreshing Bronze will produce a transient mismatch. The test blocks the pipeline for a condition that self-resolves on the next incremental run.
- **Cost:** Each `COUNT(*)` on a 100B+ row table scans the entire table. Two tables = 2x scan. At scale this is significant Snowflake credit burn.

### Recommendations

1. **Downgrade Gold traces `equal_rowcount` tests to `severity: warn`** for chains with >1B traces rows (Arbitrum, Ethereum, BSC, Polygon, Optimism, Avalanche, Gnosis, Ink, Linea). This matches the precedent set by PR #3184 for Iceberg rowcount tests.
2. **Consider replacing `equal_rowcount` with a lighter-weight test** for very large tables — e.g., compare only the incremental window's row count rather than the full table.
3. **Document the full-refresh workflow**: When running `--full-refresh` on Gold, the upstream layer must also be refreshed or the rowcount test should be skipped with `--exclude` flag.

### Resolution (2026-03-13)

All three recommendations implemented in branch `akhil/tech-debt-friday-03-13-26`:

1. **Created `date_bounded_rowcount` custom test macro** (`nextgen_dbt/macros/tests/test_date_bounded_rowcount.sql`) — compares `COUNT(*)` within a 7-day window (excluding today to avoid mid-pipeline noise) instead of full table scans.
2. **Replaced `equal_rowcount` with `date_bounded_rowcount`** on all 8 Flipside gold traces tests and Plasma bronze traces test. Warehouses downgraded from 2XL/3XL → SMALL. Severity set to `warn`.
3. **Replaced `relationships` with `dbt_utils.relationships_where`** on 5 Goldsky gold traces FK tests, adding 7-day `block_date` bounds. Warehouses downgraded to SMALL. Severity set to `warn`.
4. **Removed legacy `unique_fact_plasma_events` test** — redundant with nextgen `gold_events_rowcount_matches_silver` and merge-config uniqueness enforcement.

**Estimated cost impact:** ~99% scan reduction on trace tables, ~16x warehouse credit reduction per test execution. Based on 30-day Snowflake query history: these tests consumed 150+ hours of compute time and scanned 12.6 TB of data.

---

## Risk 2: Redundant Uniqueness Tests (Resolved)

### What It Was

Goldsky RAW models had `unique_combination_of_columns` tests despite having two layers of uniqueness enforcement:
1. `qualify row_number() over (partition by ... order by ... desc) = 1` in the model SQL
2. `unique_key` + `incremental_strategy: merge` in the model config

Silver models across multiple providers (Goldsky, Flipside, Dune) had similar `unique` or `unique_combination_of_columns` tests despite the same `unique_key` merge config.

### Impact

- Ink `raw_traces_unique_pk`: **14,179 seconds** (3.9 hours) on 10.9B rows, causing Snowflake auth token expiry
- Every Goldsky RAW model had these tests — **53 tests** across 14 chains
- Silver layer had **17 additional tests** across 6 chains

### Resolution

- PR #3193: Removed Ink `raw_traces_unique_pk` (targeted fix)
- PR #3194: Removed all 70 redundant uniqueness tests (53 RAW + 17 Silver)

The `unique_key` merge config is sufficient to enforce uniqueness. The `qualify row_number()` dedup provides an additional guarantee at the SQL level. Testing uniqueness on top of both is triple-redundant and expensive.

---

## Risk 3: Tests on Disabled Models (Dead Code)

### What It Is

Some Silver models are `enabled: false` (disabled as optimization — Gold reads from Bronze directly) but still have tests defined. dbt skips tests on disabled models, so these tests never execute.

### Affected Models

| Chain | Model | Test | Status |
|-------|-------|------|--------|
| Worldchain | `silver_worldchain_blocks` | `equal_rowcount` vs Bronze | Dead code |
| Gnosis | `silver_gnosis_blocks` | `recency` | Dead code |
| Gnosis | `silver_gnosis_transactions` | `recency` | Dead code |
| Gnosis | `silver_gnosis_events` | `recency` | Dead code |
| Gnosis | `silver_gnosis_traces` | `recency` | Dead code |
| Sei | `silver_sei_blocks` | `recency` | Dead code |
| Sei | `silver_sei_transactions` | `recency` | Dead code |
| Kaia | `silver_kaia_blocks` | `recency` | Dead code |
| Kaia | `silver_kaia_transactions` | `recency` | Dead code |

### Risk Level

**Low.** These tests never run and have no performance impact. They create schema maintenance burden (must be updated if test syntax changes) and may confuse developers who see tests defined but never executing.

### Recommendation

Clean these up as part of routine maintenance. Either remove the test blocks entirely from disabled models, or remove the full model entry and leave only the model name with `enabled: false`.

---

## Risk 4: `compare_to_legacy` Test Lifecycle

### What It Is

The `compare_to_legacy` custom test macro compares Gold models against legacy `fact_*` tables in `PC_DBT_DB.PROD`. It validates that nextgen migration produces equivalent data. There are **~60 `compare_to_legacy` tests** across **27 chains** (was 33 across 15 when originally written; has grown as more chains were migrated).

### How It Works

- Auto-derives the legacy table name from the Gold model name (`gold_{chain}_{type}` → `fact_{chain}_{type}`)
- Compares row-level data and daily aggregates within a lookback window (default 3 days)
- Handles type-aware comparison: numeric (strict equality), timestamp (exact match), varchar (NULL/empty normalized)

### The Risk

These tests depend on legacy tables continuing to exist and receive fresh data. When legacy models are decommissioned:
1. The tests will **fail** if legacy tables are dropped
2. The tests will produce **false positives** if legacy tables stop receiving updates (stale data mismatch)
3. The tests will produce **false negatives** if legacy tables are frozen but not dropped (comparing against stale-but-matching data)

### Chains with `compare_to_legacy` Tests

abstract, arbitrum, avalanche, base, berachain, bsc, celo, codex, ethereum, gnosis, hyperevm, ink, kaia, linea, monad, optimism, plasma, plume, polygon, sei, soneium, sonic, story, tron, unichain, worldchain, zksync

### Recommendation

1. **Track migration completion per chain.** When a chain is fully migrated and validated, remove its `compare_to_legacy` tests.
2. **Do not leave these tests in place indefinitely.** They serve a migration validation purpose and should be treated as temporary.
3. **Consider a migration status flag** in the chain seed or `dbt_project.yml` that controls whether `compare_to_legacy` tests are enabled for a given chain.

---

## Risk 5: No Warn-Severity Tests on Chain Models

### What It Is

Every test in the chain model schema files uses dbt's default severity (`error`). There are no `severity: warn` overrides on any chain model tests. This means any test failure — even for expected transient conditions — blocks the entire pipeline.

### Why This Matters

Some test failures are expected and transient:
- `equal_rowcount` mismatch after a Gold `--full-refresh` without upstream refresh
- `recency` failures during planned maintenance windows or provider outages
- `compare_to_legacy` mismatches when legacy and nextgen pipelines process data at different cadences

### Precedent

PR #3184 set the precedent by downgrading `gold_iceberg_row_count_match` tests from `error` to `warn` severity. This allows the pipeline to complete while still surfacing the discrepancy in logs and dbt test results.

### Recommendation

Evaluate which tests should be `warn` vs `error`:

| Test Type | Recommended Severity | Rationale |
|-----------|---------------------|-----------|
| `equal_rowcount` (Gold traces, large chains) | `warn` | Transient mismatches expected; overflow breaks reporting |
| `equal_rowcount` (Gold blocks/txs/events) | `error` | Smaller tables, fast to run, real problems if mismatched |
| `equal_rowcount` (Bronze vs RAW) | `error` | Same layer, should always match |
| `timestamp_range_match` | `error` | Catches real data gaps |
| `compare_to_legacy` | `warn` | Migration validation, not production-critical |
| `recency` | `error` | Catches pipeline staleness — critical for freshness |
| Column-level `not_null` | `error` | Data integrity |

---

## Inventory of Custom Test Macros

### `timestamp_range_match`

- **Location:** `macros/tests/test_timestamp_range_match.sql`
- **Usage:** ~232 occurrences across ~42 schema files (Bronze and Silver layers; increased from 190 as chains were added)
- **Purpose:** Validates that downstream has the same or wider timestamp range than upstream. Catches gaps in data coverage between medallion layers.
- **Risk Level:** Low. Lightweight test (compares MIN/MAX timestamps, not full scans).
- **Assessment:** Valuable. Keep as-is.

### `compare_to_legacy`

- **Location:** `macros/tests/test_compare_to_legacy.sql`
- **Usage:** ~60 occurrences across 27 Gold schema files (increased from 33 across 15 as more chains were migrated)
- **Purpose:** Migration validation — compares Gold models against legacy `fact_*` tables.
- **Risk Level:** Medium. Will break when legacy tables are decommissioned.
- **Assessment:** Temporary. Remove per-chain as migration is validated and legacy decommissioned.

### `dbt_utils.equal_rowcount`

- **Location:** dbt-utils package (external)
- **Usage:** ~60 occurrences across 28 schema files (reduced from 178 across 51; many redundant tests removed per PR #3194)
- **Purpose:** Validates row count parity between layers.
- **Risk Level:** High on large tables (traces). Low on small tables (blocks).
- **Assessment:** Downgrade to `warn` severity for traces on chains with >1B rows.

---

## Full Test Count by Type

| Test Type | Layer | Count | Status |
|-----------|-------|-------|--------|
| `equal_rowcount` | Bronze, Gold | ~60 | Active (reduced from 178) |
| `timestamp_range_match` | Bronze, Silver | ~232 | Active (increased from 190) |
| `compare_to_legacy` | Gold | ~60 | Active (temporary; increased from 33 as chains were added) |
| `unique_combination_of_columns` | RAW | 0 | Removed in PR #3194 (was 53) |
| `unique` / `unique_combination_of_columns` | Silver | 0 | Removed in PR #3194 (was 17) |
| `recency` | Silver (disabled models) | ~9 | Dead code |
| `equal_rowcount` | Silver (disabled) | 1 | Dead code |
| Column-level `not_null` | All layers | ~200+ | Active |
| Column-level `unique` | Various | ~20+ | Active |
| Column-level `relationships` | Silver | ~10+ | Active |
