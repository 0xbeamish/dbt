# Chain Migration Validation Report: Polygon

## Summary
- **Chain:** Polygon PoS (chain_id 137)
- **Provider:** Flipside
- **Chain Type:** L1 (PoS sidechain)
- **Migration Date:** 2026-02-03 (original), 2026-02-18 (God PR re-validation)
- **Validator:** Claude (re-validation)
- **Reference Chain:** Ethereum (Flipside L1)
- **Status:** PASS

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 0. Orientation | PASS | Flipside L1. 4 fact types. Silver fully deprecated (Flipside provides tx addresses in RAW). |
| 1. Legacy Completeness | PASS | ~48 legacy models traced — all derivations. No true data gaps. |
| 2. RAW Layer | PASS | No forbidden patterns. No NULL-padding, no LOWER(), no computed columns. |
| 3. Bronze Layer | PASS | `additional_chain_metadata` NULL on all 4 models (correct for L1). Gas Gwei→Wei conversion correct. No stale override columns. |
| 4. Silver Layer | PASS | All 4 models DEPRECATED (`enabled=false`). Correct — Flipside provides tx addresses in RAW, no enrichment needed. |
| 5. Gold Layer | PASS | All 4 models have correct config. Transactions 24-column slim schema. `l1_fee` correctly returns NULL via `additional_chain_metadata:l1_settlement_data:l1_fee::float`. |
| 6. Schema.yml | PASS | All 4 layers present. Column counts match SQL. Tests defined (rowcount + legacy comparison). |
| 7. Project Config | PASS | `enabled: true`, `fact_types: ["blocks", "events", "transactions", "traces"]`. Chain seed correct. 22 protocol contracts in seed. |
| 8. Cross-Chain Consistency | PASS | Full parity with Ethereum across all layers. Only justified differences (Ethereum has blob/Beacon/EIP-7702 fields, Polygon does not). |

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Legacy Model Inventory

~48 legacy models found across `models/staging/polygon/` (8), `models/projects/polygon/` (~25), and shared macros (~15 Polygon-specific invocations).

**All are derivations — no true data gaps.**

| Legacy Model Category | Count | Ultimate Source | Classification | Nextgen Placement |
|---|---|---|---|---|
| Core facts (events, transactions, blocks, traces) | 4 | Flipside `fact_event_logs`, `fact_transactions`, `fact_blocks`, `fact_traces` | Derivation | Gold (same sources) |
| Decoded events (`fact_polygon_decoded_events`) | 1 | `ez_decoded_event_logs` → `fact_event_logs` | Derivation | Decoded events layer (post-Gold) |
| Token transfers (`fact_polygon_token_transfers`) | 1 | `ez_token_transfers` → `fact_event_logs` Transfer filter | Derivation | Decoded events layer (post-Gold) |
| Stablecoin transfers + breakdowns | ~6 | `fact_polygon_token_transfers` → decoded events | Derivation | Decoded events layer (post-Gold) |
| DEX volumes (`fact_polygon_daily_dex_volumes`) | 1 | Dune `DEX_VOLUMES.trades` (external) | Derivation | External source / analytics layer |
| Address balances + credits/debits | ~4 | `fact_polygon_token_transfers` → decoded events | Derivation | Decoded events layer (post-Gold) |
| Bot/sybil detection (`dim_polygon_bots`, `fact_polygon_daily_sleep`) | 2 | `fact_polygon_transactions` via macros | Derivation | Analytics/BAM layer |
| Fundamental metrics (`fact_polygon_fundamental_metrics`) | 1 | `fact_polygon_transactions` via `get_fundamental_data_for_chain` macro | Derivation | Analytics/metrics layer |
| Rolling active addresses | 1 | `fact_polygon_transactions` via `rolling_active_addresses` macro | Derivation | Analytics/metrics layer |
| `ez_polygon_metrics` | 1 | fundamental_metrics + dex_volumes + stablecoin | Derivation | Analytics/metrics layer |
| Project-specific models (Aave, Uniswap, QuickSwap, Balancer, Chainlink, etc.) | ~25 | decoded events / traces | Derivation | Decoded events + project layers (post-Gold) |

**Dependency chain for metrics parity:** Gold → decoded events (bottleneck) → token transfers / stablecoin / DEX / balances → metrics layer.

**No genesis tack-ins needed.** Polygon did not undergo a regenesis event. The `address_balances` macro's genesis UNION only applies to Optimism and Tron, not Polygon.

---

## Phase 2: RAW Layer Validation

| Check | Status |
|-------|--------|
| `null::` (NULL padding) | CLEAN — not found |
| `lower()` | CLEAN — not found |
| `::date as` / `md5(` / `concat_ws` (computed columns) | CLEAN — not found |
| `block_timestamp` format | `::timestamp_ntz(9)` — correct for Flipside |

**RAW column counts:**
- Blocks: 22 columns (20 source + 2 audit) — no blob/Beacon/withdrawals/requests_hash fields (correct for Polygon)
- Transactions: 29 columns (27 source + 2 audit) — no blob/authorization_list fields (correct for Polygon)
- Events: 19 columns (17 source + 2 audit) — includes `origin_from_address`, `origin_to_address` (Flipside provides)
- Traces: 26 columns (24 source + 2 audit) — includes `origin_from/to_address`, `trace_succeeded`, `error_reason`, `revert_reason`

---

## Phase 3: Bronze Layer Validation

### `additional_chain_metadata` Assessment

| Fact Type | Expression | Domains | Correct? |
|-----------|-----------|---------|----------|
| blocks | `null::variant` | None | YES — L1, no chain-specific block fields beyond standard EVM |
| transactions | `null::variant` | None | YES — L1, no blob fields, no L1 fees |
| events | `null::variant` | None | YES — no chain-specific event fields |
| traces | `null::variant` | None | YES — no chain-specific trace fields |

### Standard Transformations

| Transformation | blocks | transactions | events | traces |
|----------------|--------|-------------|--------|--------|
| LOWER() on addresses | miner | from, to | contract, origin_from, origin_to | from, to, origin_from, origin_to |
| block_date | YES | YES | YES | YES |
| Chain metadata cross join | YES | YES | YES | YES |
| source_row_hash (md5) | YES (6 fields) | YES (14 fields) | YES (8 fields) | YES (8 fields) |
| source_unique_id | YES | YES | YES | YES |
| Gas price Gwei→Wei | N/A | `* 1e9` on gas_price, effective_gas_price, max_fee_per_gas, max_priority_fee_per_gas | N/A | N/A |
| `additional_chain_metadata` NOT in hash | YES | YES | YES | YES |

### Override Columns
No stale `has_override`, `override_event_type`, or `override_decoded_log` references found anywhere in the chain's models. CLEAN.

### Unique Keys

| Table | Expected | Actual | Match? |
|-------|----------|--------|--------|
| blocks | `"block_number"` | `"block_number"` | YES |
| transactions | `"transaction_hash"` | `"transaction_hash"` | YES |
| events | `["transaction_hash", "event_index"]` | `["transaction_hash", "event_index"]` | YES |
| traces | `["transaction_hash", "trace_index"]` | `["transaction_hash", "trace_index"]` | YES |

---

## Phase 4: Silver Layer Validation

| Model | Status | Reason |
|-------|--------|--------|
| silver_polygon_blocks | DEPRECATED (`enabled=false`) | No enrichment needed |
| silver_polygon_transactions | DEPRECATED (`enabled=false`) | No enrichment needed |
| silver_polygon_events | DEPRECATED (`enabled=false`) | Flipside provides tx addresses in RAW |
| silver_polygon_traces | DEPRECATED (`enabled=false`) | Flipside provides tx addresses in RAW |

Correct for Flipside provider — tx_from_address, tx_to_address, origin_function_signature, and tx_succeeded are all provided directly in the Flipside source, so no Silver JOIN enrichment is needed.

---

## Phase 5: Gold Layer Validation

### Configuration

| Model | materialized | incremental_strategy | cluster_by | warehouse | pre_hook |
|-------|-------------|---------------------|-----------|-----------|----------|
| gold_polygon_blocks | incremental | merge | block_date | NEXTGEN_POLYGON_SMALL | dynamic_warehouse_prehook(SMALL, XL) |
| gold_polygon_transactions | incremental | merge | block_date | NEXTGEN_POLYGON_SMALL | dynamic_warehouse_prehook(SMALL, XL) |
| gold_polygon_events | incremental | merge | block_date | NEXTGEN_POLYGON_MEDIUM | dynamic_warehouse_prehook(MEDIUM, 2XL) |
| gold_polygon_traces | incremental | merge | block_date | NEXTGEN_POLYGON_MEDIUM | dynamic_warehouse_prehook(MEDIUM, 2XL) |

### Gold Transactions — 24-Column Schema

Verified exact column set and order:
```
block_number, block_timestamp, block_date, transaction_hash,
from_address, to_address, origin_function_signature, value,
tx_fee, tx_succeeded, gas_used, effective_gas_price,
transaction_index, chain, artemis_chain_id,
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas, value_precise_raw,
l1_fee,
input_data,
ingested_at, source_row_hash
```

`l1_fee` extraction: `additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee` — correctly returns NULL for this L1 chain.

### Gold Data Flow

| Model | Source | Reason |
|-------|--------|--------|
| gold_polygon_blocks | bronze_polygon_blocks | Silver deprecated |
| gold_polygon_transactions | bronze_polygon_transactions | Silver deprecated |
| gold_polygon_events | bronze_polygon_events | Flipside provides tx addresses in RAW |
| gold_polygon_traces | bronze_polygon_traces | Flipside provides tx addresses in RAW |

### Gold Blocks — NULL-Padded Columns (8)
blob_gas_used, excess_blob_gas, total_difficulty, parent_beacon_block_root, withdrawals, withdrawals_root, requests_hash — all appropriately NULL-padded for Polygon. Builder fields hardcoded to defaults (Unknown/Non-Censoring/Block Proposer).

---

## Phase 6: Schema.yml Validation

| Layer | File | Tests | `additional_chain_metadata` Documented |
|-------|------|-------|---------------------------------------|
| RAW | YES | N/A (unique_key in config) | N/A (not in RAW) |
| Bronze | YES | equal_rowcount (4), timestamp_range_match (4) | YES — all 4 models: NULL |
| Silver | YES | N/A (deprecated) | N/A |
| Gold | YES | equal_rowcount (4), compare_to_legacy (blocks, transactions, events) | YES — all 4 models: NULL |

### Gold Schema.yml Column Counts

| Model | SQL Columns | Schema.yml Columns | Match? |
|-------|------------|-------------------|--------|
| gold_polygon_blocks | 41 | 41 | YES |
| gold_polygon_transactions | 24 | 24 | YES |
| gold_polygon_events | 27 | 27 | YES |
| gold_polygon_traces | 34 | 34 | YES |

---

## Phase 7: Project Config + Seeds

| Check | Status |
|-------|--------|
| dbt_project.yml `enabled` | `true` |
| dbt_project.yml `fact_types` | `["blocks", "events", "traces", "transactions"]` — all 4 |
| Chain seed | chain_id 137, POL/18, layer-1, no settlement chain, coingecko_id=polygon-ecosystem-token |
| Protocol contracts | 22 contracts in seed (20 stablecoins + WPOL + Ether Bridge on Ethereum) |
| Protocols | All protocol_codes exist in protocols_seed.csv |

---

## Phase 8: Cross-Chain Consistency (vs Ethereum)

Full comparison against Ethereum (Flipside L1 reference):

### RAW Layer Differences

| Aspect | Ethereum | Polygon | Justified? |
|--------|----------|---------|-----------|
| Blocks — blob fields | blob_gas_used, excess_blob_gas (real) | Absent | YES — Polygon has no EIP-4844 |
| Blocks — Beacon fields | parent_beacon_block_root, withdrawals, withdrawals_root, requests_hash (real) | Absent | YES — Polygon has no Beacon Chain |
| Transactions — blob fields | blob_versioned_hashes, max_fee_per_blob_gas, blob_gas_used, blob_gas_price (real) | Absent | YES — no EIP-4844 |
| Transactions — EIP-7702 | authorization_list (real) | Absent | YES — no Prague upgrade |
| Events | Identical | Identical | CONSISTENT |
| Traces | Identical | Identical | CONSISTENT |

### Bronze Layer

| Component | Finding | Status |
|-----------|---------|--------|
| `additional_chain_metadata` | Both `null::variant` | CONSISTENT |
| Gas price conversion | Both `* 1e9` (Flipside Gwei→Wei) | CONSISTENT |
| Address normalization | Same LOWER() pattern | CONSISTENT |
| Hash field sets | Same core fields (Polygon omits blob/auth fields from hash) | CONSISTENT |

### Gold Layer

| Component | Finding | Status |
|-----------|---------|--------|
| Transactions 24-col schema | Identical column set and order | CONSISTENT |
| `l1_fee` extraction | Both use same expression; both return NULL | CONSISTENT |
| Blocks — NULL padding | Polygon NULL-pads 8 fields; Ethereum has real data for blob/Beacon fields | JUSTIFIED |
| Events | Both read from Bronze (Silver deprecated) | CONSISTENT |
| Traces | Both read from Bronze (Silver deprecated) | CONSISTENT |

---

## Findings

| Sev | Issue | Status |
|-----|-------|--------|
| P2 (Info) | **No true data gaps.** All ~48 legacy models traced — all derivations of data already in Gold or external sources (Dune DEX). No genesis tack-ins needed (Polygon had no regenesis). Bottleneck for metrics parity is decoded events layer. |
| P2 (Info) | **Heavy specialty model set.** ~25 project-specific models (Aave V3, Uniswap V3, QuickSwap, Balancer V2, Chainlink, Lido/stMATIC, stablecoin breakdowns, bridge transfers). All derivations of Gold data. One of the largest legacy specialty sets alongside BSC and Ethereum. |
| P2 (Info) | **Polygon-specific warehouse sizing.** Events and traces use `NEXTGEN_POLYGON_MEDIUM` (not SMALL) with 2XL dynamic — reflecting Polygon's high transaction volume (~7M txns/day, ~93M events/day). |
