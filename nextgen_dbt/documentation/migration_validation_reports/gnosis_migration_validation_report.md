# Gnosis NextGen Migration Validation Report (Re-validation #2)

**PR:** #3079 (`akhil/nextgen-god-branch`)
**Date:** 2026-03-03 (re-validated; supersedes 2026-02-18 report)
**Validator:** Claude Code (automated)
**Reference chain:** Ethereum (Flipside L1)

---

## Chain Context

| Attribute | Value |
|-----------|-------|
| Provider | Flipside |
| Source database | `GNOSIS_FLIPSIDE` (was `GNOSIS_FLIPSIDE_OSS` — corrected this pass) |
| Chain type | L1 (layer-1, smart-contracts) |
| Chain ID | 100 (eip155:100) |
| Native token | XDAI (18 decimals) |
| Silver status | All 4 deprecated (enabled=false) |
| Special patterns | AUTHOR field packed into `additional_chain_metadata:consensus` (xDai block author) |
| **Operational status** | **DISABLED — `+enabled: false` in dbt_project.yml** |

---

## Phase Results Summary

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 1 | Legacy completeness | **PASS** | 41 legacy models traced; no true data gaps in core pipeline |
| 2 | RAW layer | **PASS** | Clean — no forbidden patterns; source database fix applied |
| 3 | Bronze layer | **PASS** | All transforms correct; `additional_chain_metadata` properly implemented |
| 4 | Silver layer | **PASS** | All 4 deprecated; correct for Flipside L1 with no genesis |
| 5 | Gold layer | **PASS** | Syntax error in transactions fixed; gold_columns macro, cluster_by, warehouse config correct |
| 6 | Schema.yml | **PASS** | All layers have schema.yml; tests present |
| 7 | Project config + seeds | **PASS** | Chain seed correct; protocol contracts validated |
| 8 | Cross-chain consistency | **PASS** | Matches Ethereum reference with justified differences |

**Overall: PASS (validation, 2 issues fixed) · DISABLED (`+enabled: false`)**

---

## Issues Found & Fixed (This Pass)

| Sev | Issue | Status |
|-----|-------|--------|
| P0 | **Sources.yml commented out + wrong database name.** `gnosis_sources.yml` was entirely commented out and referenced `GNOSIS_FLIPSIDE_OSS` (doesn't exist). Actual database is `GNOSIS_FLIPSIDE`. All 4 RAW models referenced the wrong source. | **FIXED** — Uncommented sources.yml, corrected database to `GNOSIS_FLIPSIDE`, updated all 4 RAW models |
| P0 | **Gold transactions syntax error.** `gold_gnosis_transactions.sql` had duplicate `) }}` on line 19 — would cause Jinja compilation error. | **FIXED** — Removed stray `) }}` |

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Inventory

41 legacy models inventoried across 9 project areas:

| Area | Count | Source Classification |
|------|-------|----------------------|
| Core chain (staging/gnosis) | 5 | Derivations of Gold blocks/transactions |
| GnosisPay | 5 | Token transfer derivations |
| Aave V3 | 7 | Decoded events + RPC extract |
| Spark | 5 | Decoded events + RPC extract |
| Balancer V2 | 5 | Decoded events |
| Chainlink | 6 | Decoded events + token transfers |
| Sushiswap | 3 | Decoded events + traces |
| LayerZero | 3 | Gold events (topic filtering) |
| Core metrics | 2 | Dashboard aggregation |

### Source Tracing Results

**No true data gaps exist in the core pipeline.**

| Classification | Count | Details |
|----------------|-------|---------|
| Derivation (Gold events/traces/transactions/blocks) | 27 | All Aave, Balancer, Chainlink, Sushiswap, LayerZero, GnosisPay models |
| Independent Dune source | 2 | `fact_gnosis_daily_dex_volumes`, `fact_gnosis_hourly_prices` |
| Independent RPC extract (PROD_LANDING) | 2 | `raw_aave_v3_gnosis_rpc_data`, `raw_spark_gnosis_rpc_data` |
| Seed data (hardcoded VALUES) | 2 | Chainlink operator meta + oracle addresses |
| Dead code (source commented out) | 2 | Aave/Spark flashloan fees (`GNOSIS_FLIPSIDE_DEFI` never existed) |
| Potential gap: `dim_contracts` | 2 | Balancer/Sushiswap TVL use `GNOSIS_FLIPSIDE_OSS.dim_contracts` |

### Dependency Chain for Metrics Parity

```
Gold events/traces ──▶ decoded events (BOTTLENECK) ──▶ token transfers / Balancer / Aave / Chainlink ──▶ ez_metrics
```

---

## Phase 2: RAW Layer

### Forbidden Pattern Scan: CLEAN

| Pattern | Result |
|---------|--------|
| `null::` (NULL padding) | None found |
| `lower()` | None found |
| `::date as` / `md5(` / `concat_ws` (computed columns) | None found |

### Cross-Provider RAW Comparison (vs Ethereum)

| Fact Type | Differences | Justified? |
|-----------|-------------|------------|
| blocks | +`total_difficulty`, +`author` | YES — Gnosis-specific consensus fields |
| events | Exact match | N/A |
| transactions | -4 blob cols, -1 auth_list, -3 sig (R/S/V) | YES — EIP-4844/7702 not supported; R/S/V not provided |
| traces | Exact match | N/A |

### Source Database Fix (Applied)

| Before | After |
|--------|-------|
| `gnosis_sources.yml` entirely commented out | Uncommented with correct structure |
| `database: gnosis_flipside_oss` | `database: gnosis_flipside` |
| `source("GNOSIS_FLIPSIDE_OSS", ...)` in 4 RAW models | `source("GNOSIS_FLIPSIDE", ...)` |

---

## Phase 3: Bronze Layer

### Standard Transformation Checklist

| Transformation | blocks | transactions | events | traces |
|----------------|--------|-------------|--------|--------|
| LOWER() on addresses | miner | from/to | contract, tx_from, tx_to | from, to, tx_from, tx_to |
| block_date | Yes | Yes | Yes | Yes |
| Chain metadata cross join | Yes | Yes | Yes | Yes |
| source_row_hash (md5) | 8 fields | 14 fields | 8 fields | 8 fields |
| source_unique_id | Yes | Yes | Yes | Yes |
| Gas Gwei to Wei | N/A | Yes (*1e9) | N/A | N/A |

### `additional_chain_metadata` Assessment

| Fact Type | Expression | Domains | Correct? |
|-----------|-----------|---------|----------|
| **blocks** | `object_construct_keep_null(...)` | `blobs` (blob_gas_used, excess_blob_gas) + `consensus` (difficulty, total_difficulty, mix_hash, sha3_uncles, uncle_blocks, parent_beacon_block_root, withdrawals, withdrawals_root, requests_hash, author) | YES |
| **transactions** | `null::variant` | None | YES — L1, no blob/L2 fields in source |
| **events** | `null::variant` | None | YES |
| **traces** | `null::variant` | None | YES |

`additional_chain_metadata` is NOT in any source_row_hash. No stale override columns found.

### Unique Keys: All Correct

blocks=`"block_number"`, transactions=`"transaction_hash"`, events=`["transaction_hash", "event_index"]`, traces=`["transaction_hash", "trace_index"]`

---

## Phase 4: Silver Layer

All 4 Silver models are properly deprecated stubs with `enabled=false`, `group="gnosis"`, and `select null as deprecated`. Correct for Flipside L1 with no genesis tack-ins.

---

## Phase 5: Gold Layer

### Configuration: All Correct

All 4 Gold models: `materialized="incremental"`, `incremental_strategy="merge"`, `cluster_by=["block_date"]`, `snowflake_warehouse='NEXTGEN_GNOSIS_SMALL'`, `pre_hook=[dynamic_warehouse_prehook('NEXTGEN_GNOSIS_SMALL', 'NEXTGEN_GNOSIS_XL')]`.

### Gold Columns Macro: All 4 Models Use Standard Macros

| Model | Macro |
|-------|-------|
| blocks | `gold_columns('evm', 'blocks')` |
| events | `gold_columns('evm', 'events')` |
| transactions | `gold_columns('evm', 'transactions')` |
| traces | `gold_columns('evm', 'traces')` |

### Syntax Error Fix (Applied)

`gold_gnosis_transactions.sql` had duplicate `) }}` on lines 18-19. Removed stray line 19.

### No Stale Columns

No `has_override`, `override_event_type`, `override_decoded_log`, `builder_entity`, `builder_category` anywhere.

---

## Phase 6: Schema.yml

All 4 layers have schema.yml. `additional_chain_metadata` documented in Bronze and Gold schema.yml with chain-specific context.

### Tests

| Test | Present? |
|------|----------|
| Gold `equal_rowcount` vs Bronze (all 4) | Yes |
| Gold blocks `compare_to_legacy` | Yes |
| Bronze `equal_rowcount` vs RAW (all 4) | Yes |
| Bronze `timestamp_range_match` vs RAW (all 4) | Yes |

### Test Coverage Gaps (vs Ethereum reference)

| Layer | Model | Test | Gap? |
|-------|-------|------|------|
| Gold | transactions | compare_to_legacy | **MISSING** (Ethereum has it) |
| Gold | events | compare_to_legacy | **MISSING** (Ethereum has it) |

Informational only — legacy comparison tests are optional.

---

## Phase 7: Project Config + Seeds

- **dbt_project.yml:** `+enabled: false`, `+group: gnosis`
- **Chain seed:** layer-1, smart-contracts, chain_id 100, XDAI/18
- **Protocol contracts:** 7 entries (monerium x3, gnosis_pay x2, spark_fi x2). All `protocol_code`s exist in `protocols_seed.csv`.

---

## Phase 8: Cross-Chain Consistency (vs Ethereum Reference)

| Area | Ethereum | Gnosis | Justified? |
|------|----------|---------|-----------:|
| Bronze blocks `additional_chain_metadata` | `blobs` + `consensus` domains | `blobs` + `consensus` domains (with author, total_difficulty) | YES |
| Bronze TX `additional_chain_metadata` | `blobs` + `eip7702_delegation_data` | `null::variant` | YES — Gnosis has no EIP-4844/7702 |
| Bronze TX signature fields | `r`, `s`, `v`, `y_parity`, `access_list` | `y_parity`, `access_list` only | YES |
| Gold TX source | Silver (genesis UNION) | Bronze (direct) | YES — no genesis tack-in |
| Gold schemas | 26-col blocks, 25-col events, 24-col txns, 22-col traces | Matches (via gold_columns macro) | YES |

No unjustified differences.

---

## Warehouse Sizing

| Fact Type | Source Rows | Warehouse (incr/burst) | Status |
|-----------|-------------|------------------------|--------|
| traces | 8.0B | SMALL/XL | Correct (<10B) |
| events | 7.2B | SMALL/XL | Correct (<10B) |
| transactions | 342.6M | SMALL/XL | Correct |
| blocks | 45.0M | SMALL/XL | Correct |

Warehouses `NEXTGEN_GNOSIS_SMALL` and `NEXTGEN_GNOSIS_XL` both exist in Snowflake.

---

## Deployment Readiness

| Check | Status |
|-------|--------|
| `+enabled` in dbt_project.yml | **false** |
| `+group` in dbt_project.yml | gnosis |
| Dagster job | **NOT FOUND** |
| Dagster schedule | **NOT FOUND** |
| Source database exists | **Yes** (`GNOSIS_FLIPSIDE`, 4 tables, 15.7B total rows) |
| Warehouses exist | **Yes** (SMALL + XL) |

### Activation Checklist

1. Flip `+enabled: true` in `dbt_project.yml`
2. Create Dagster job + schedule in `chain_jobs.py`
3. Deploy dbt + Dagster
4. Trigger manual `--full-refresh` to bootstrap tables
5. Daily schedule handles incremental runs after bootstrap

---

## Changes from Previous Report (2026-02-18)

| Item | Previous | Current |
|------|----------|---------|
| Source database | `GNOSIS_FLIPSIDE_OSS` (wrong, commented out) | **FIXED** — `GNOSIS_FLIPSIDE` (uncommented, correct) |
| Gold transactions syntax | Duplicate `) }}` | **FIXED** — removed stray closing |
| Data source status | "Flipside dropped source (rugpulled)" | Data EXISTS in `GNOSIS_FLIPSIDE` (8B traces, 7.2B events) |
| `additional_chain_metadata` blocks | Documented as `consensus` only | Updated to `blobs` + `consensus` (full packing) |
| Legacy model count | ~28 | 41 (comprehensive inventory) |

---

*Generated by `/validate-final-chain-migration gnosis`*
