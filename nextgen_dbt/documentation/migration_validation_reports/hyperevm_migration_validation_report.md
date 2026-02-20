# HyperEVM NextGen Migration Validation Report (God PR Re-validation)

**PR:** #3079 (`akhil/nextgen-god-branch`)
**Date:** 2026-02-18
**Validator:** Claude Code (automated)
**Reference chain:** Berachain (Goldsky L1)

---

## Chain Context

| Attribute | Value |
|-----------|-------|
| Provider | Goldsky |
| Chain type | L1 (layer-1, smart-contracts) |
| Chain ID | 999 (eip155:999) |
| Native token | HYPE (18 decimals) |
| Silver status | blocks/transactions deprecated; events/traces ACTIVE (tx addr enrichment + events backfill/missing UNION) |
| Special patterns | Three-source events UNION (main + backfill + missing), bad transaction exclusion, CCTP bridge tracking |

---

## Phase Results Summary

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 1 | Legacy completeness | **PASS** | 25 legacy models traced; no true data gaps in core pipeline |
| 2 | RAW layer | **PASS** | Clean — `null::` in missing_events justified (JSON source lacks fields) |
| 3 | Bronze layer | **PASS** | All transforms correct; `additional_chain_metadata` properly implemented |
| 4 | Silver layer | **PASS** | blocks/txns deprecated; events/traces active for Goldsky enrichment |
| 5 | Gold layer | **PASS** | 24-col transactions, l1_fee extraction, cluster_by, warehouse config |
| 6 | Schema.yml | **PASS (P2 docs)** | All layers have schema.yml; Gold transactions schema.yml has massive drift |
| 7 | Project config + seeds | **PASS (P1 seeds)** | enabled=true, all 4 fact types; 2 protocol_codes missing from protocols_seed.csv |
| 8 | Cross-chain consistency | **PASS** | Matches Berachain reference with justified differences |

**Overall: PASS**

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Inventory

- **Staging (hyperevm):** 22 models in `models/staging/hyperevm/`
- **Projects (hyperevm):** 3 models in `models/projects/hyperevm/`
- **Nextgen:** 4 core fact types (blocks, transactions, events, traces) — all present, plus backfill_events and missing_events for data quality

### Source Tracing Results

Every legacy model was traced to its ultimate source. **No true data gaps exist in the core pipeline.**

#### Core Pipeline (Goldsky Parquet)

| Legacy Model | Ultimate Source | Classification |
|-------------|----------------|----------------|
| `fact_hyperevm_blocks` | `PROD_LANDING.raw_hyperevm_blocks_parquet` | **External** — data in Gold blocks |
| `fact_hyperevm_transactions` | `PROD_LANDING.raw_hyperevm_transactions_parquet` | **External** — data in Gold transactions |
| `fact_hyperevm_events` | `PROD_LANDING.raw_hyperevm_logs_parquet` + `missing_hyperevm_logs` | **External** — data in Gold events |
| `fact_hyperevm_traces` | `PROD_LANDING.raw_hyperevm_traces_parquet` | **External** — data in Gold traces |

#### Decoded Events Layer (post-Gold)

| Legacy Model | Ultimate Source | Classification |
|-------------|----------------|----------------|
| `fact_hyperevm_decoded_events` | `fact_hyperevm_events` + `dim_events_silver` (ABI decoder) | **Derivation** — decoded events layer |
| `fact_hyperevm_token_transfers` | `fact_hyperevm_decoded_events` (Transfer topic) | **Derivation** — decoded events layer |
| `fact_hyperevm_stablecoin_transfers` | `fact_hyperevm_decoded_events` + stablecoin contracts | **Derivation** — decoded events layer |
| `fact_hyperevm_cctp_message_received` | `fact_hyperevm_decoded_events` (CCTP contract) | **Derivation** — decoded events layer |

#### Trace-Derived Layer (post-Gold)

| Legacy Model | Ultimate Source | Classification |
|-------------|----------------|----------------|
| `fact_hyperevm_native_token_transfers` | `fact_hyperevm_traces` + `fact_hyperevm_transactions` | **Derivation** — trace-derived layer |
| `fact_hyperevm_transfers` | native + token transfers | **Derivation** — trace-derived layer |
| `dim_hyperevm_eoa_addresses` | `PROD_LANDING.raw_hyperevm_transactions_parquet` | **Derivation** — address dimension |

#### Analytics/Metrics Layer

| Legacy Model | Ultimate Source | Classification |
|-------------|----------------|----------------|
| `fact_hyperevm_address_balances` | token + native transfers | **Derivation** — analytics layer |
| `fact_hyperevm_address_credits` | token + native transfers | **Derivation** — analytics layer |
| `fact_hyperevm_address_debits` | token + native transfers | **Derivation** — analytics layer |
| `fact_hyperevm_daily_active_users` | stablecoin transfers + EOA addresses | **Derivation** — analytics layer |
| `fact_hyperevm_stablecoin_balances` | address balances + stablecoin contracts | **Derivation** — analytics layer |
| `fact_hyperevm_stablecoin_metrics_all` | stablecoin transfers | **Derivation** — metrics layer |
| `fact_hyperevm_stablecoin_metrics_artemis` | stablecoin transfers | **Derivation** — metrics layer |
| `fact_hyperevm_stablecoin_metrics_p2p` | stablecoin transfers | **Derivation** — metrics layer |
| `fact_hyperevm_p2p_stablecoin_transfers` | stablecoin transfers | **Derivation** — analytics layer |
| `fact_hyperevm_cctp_usdc_mints` | CCTP messages + token transfers | **Derivation** — analytics layer |
| `ez_hyperevm_stablecoin_metrics_by_address_with_labels` | stablecoin transfers (via macro) | **Derivation** — metrics layer |
| `ez_hyperevm_fundamentals_by_token` | stablecoin transfers + DAU | **Derivation** — metrics layer |
| `ez_hyperevm_metrics_by_token` | combined metrics + date spine | **Derivation** — metrics layer |

#### Seed/Hardcoded Data

| Legacy Model | Source | Classification |
|-------------|--------|----------------|
| `fact_hyperevm_stablecoin_contracts` | Hardcoded `VALUES` (8 stablecoins) | **Seed CSV** — migrated to `protocol_contracts_seed.csv` |

### Dependency Chain for Metrics Parity

```
Gold events/traces ──▶ decoded events (BOTTLENECK) ──▶ token transfers / stablecoins / CCTP ──▶ ez_metrics
```

---

## Phase 2: RAW Layer

### Forbidden Pattern Scan

| Pattern | Result |
|---------|--------|
| `null::` (NULL padding) | Found in `raw_hyperevm_missing_events.sql` only — **JUSTIFIED** (see below) |
| `lower()` | Only in comments (CLEAN) |
| `::date as` / `md5(` / `concat_ws` (computed columns) | None found (CLEAN) |

### `null::` in raw_hyperevm_missing_events.sql — JUSTIFIED

Lines 17 and 22 use `null::varchar` for `block_hash` and `id`. These are NOT NULL-padding of provider fields — the `missing_hyperevm_logs` JSON source genuinely lacks these fields. This is schema alignment for a manual gap-fill source, same pattern as Ethereum genesis. The comments document this clearly: "Not provided in missing_hyperevm_logs."

### Goldsky Phantom Column Note

`reward_type` correctly omitted from RAW traces (documented as phantom column — confirmed via LATERAL FLATTEN, silently returns NULL from VARIANT extraction).

---

## Phase 3: Bronze Layer

### Standard Transformation Checklist

| Transformation | blocks | transactions | events | traces |
|----------------|--------|-------------|--------|--------|
| LOWER() on addresses | miner | from/to/tx_hash/receipt_contract | contract, tx_hash | from, to, tx_hash |
| block_date | Yes | Yes | Yes | Yes |
| Chain metadata cross join | Yes | Yes | Yes | Yes |
| source_row_hash (md5) | 6 fields | 19 fields | 6 fields | 8 fields |
| source_unique_id | Yes (Goldsky `id`) | Yes (Goldsky `id`) | Yes (Goldsky `id`) | Yes (Goldsky `id`) |
| Gas Gwei→Wei | N/A (Goldsky provides Wei) | N/A | N/A | N/A |

### `additional_chain_metadata` Assessment

| Fact Type | Expression | Domain | Correct? |
|-----------|-----------|--------|----------|
| **blocks** | `null::variant` | None | YES — L1, no chain-specific block fields |
| **transactions** | `object_construct_keep_null('l1_settlement_data', ..., 'blobs', ...)` | `l1_settlement_data` (5 fields) + `blobs` (1 field) | YES — Goldsky superset schema, all NULL for L1 but structurally consistent |
| **events** | `null::variant` | None | YES — no chain-specific event fields |
| **traces** | `null::variant` | None | YES — no chain-specific trace fields |

Bronze transactions packs L1 fee fields (`l1_fee`, `l1_gas_used`, `l1_gas_price`, `l1_fee_scalar`, `l1_blob_base_fee`) and blob field (`max_fee_per_blob_gas`) into `additional_chain_metadata`. For HyperEVM L1, all values are NULL but the structure is maintained for schema consistency across chains.

**Verification:** `additional_chain_metadata` is NOT in any source_row_hash computation. No stale override columns found.

### Backfill/Missing Events Models

HyperEVM has two additional Bronze event models for data quality gap-fill:
- `bronze_hyperevm_backfill_events` — 81M rows of historical gap-fill from Goldsky backfill export
- `bronze_hyperevm_missing_events` — 133K rows of manual gap-fill for known missing events

Both are schema-aligned with `bronze_hyperevm_events` for seamless UNION in Silver. Both use existence-based incremental filters (not date-based) since the data is static/historical.

### Unique Keys: All Correct

blocks=`"block_number"`, transactions=`"transaction_hash"`, events=`["transaction_hash", "event_index"]`, traces=`["transaction_hash", "trace_index"]`

---

## Phase 4: Silver Layer

### Status

| Model | Status | Justification |
|-------|--------|---------------|
| silver_hyperevm_blocks | **Deprecated** (`enabled=false`) | No enrichment needed; Gold reads from Bronze directly |
| silver_hyperevm_transactions | **Deprecated** (`enabled=false`) | No enrichment needed; Gold reads from Bronze directly |
| silver_hyperevm_events | **ACTIVE** | (1) Goldsky doesn't provide tx_from/tx_to in logs — JOIN to transactions required. (2) Three-source UNION: main + backfill + missing events with priority-based deduplication. |
| silver_hyperevm_traces | **ACTIVE** | Goldsky doesn't provide tx_from/tx_to in traces — JOIN to transactions required. |

### Silver Events — Three-Source UNION Architecture

Priority-based deduplication when same `transaction_hash` exists in multiple sources:
1. **HIGHEST:** backfill (authoritative historical data)
2. **MEDIUM:** main bronze_events (ongoing Goldsky stream)
3. **LOWEST:** missing (manual gap-fill, only used if not in other sources)

Anti-join logic uses LEFT JOIN pattern for O(n) hash lookups instead of O(n*m) NOT IN scans.

**Incremental behavior:** Only processes main bronze_events. Backfill/missing are static historical data, included only on `--full-refresh`.

### Silver Hash Chaining: Correct

Both Silver events and traces chain from Bronze hash:
```sql
md5(concat_ws('|',
    e.source_row_hash,  -- Bronze hash chained
    coalesce(lower(tx.to_address), ''),
    coalesce(lower(tx.from_address), ''),
    coalesce(tx.origin_function_signature, ''),
    coalesce(tx.tx_succeeded::varchar, '')
)) as source_row_hash
```

---

## Phase 5: Gold Layer

### Configuration: All Correct

All 4 Gold models have: `materialized="incremental"`, `incremental_strategy="merge"`, `cluster_by=["block_date"]`, `snowflake_warehouse='NEXTGEN_HYPEREVM_SMALL'`, `pre_hook=[dynamic_warehouse_prehook('NEXTGEN_HYPEREVM_SMALL', 'NEXTGEN_HYPEREVM_XL')]`.

### Gold Transactions: 24-Column Schema Verified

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

`l1_fee` extracted via `additional_chain_metadata:l1_settlement_data:l1_fee::float` — returns NULL (correct for L1).

### Gold Blocks

- NULL-padded: `mix_hash`, `blob_gas_used`, `excess_blob_gas`, `total_difficulty`, `uncle_blocks`, `parent_beacon_block_root`, `withdrawals`, `requests_hash`
- Builder defaults: `'Unknown'`, `'Non-Censoring'`, `'Unknown'`, `'Block Proposer'` (no MEV builder infrastructure)
- `additional_chain_metadata` passthrough from Bronze (NULL)
- `block_burn` carried from Bronze (gas_used * base_fee_per_gas)

### Gold Events / Traces

Both read from Silver (enrichment via tx address JOIN). Pass through all Silver columns including enriched `tx_from_address`, `tx_to_address`, `origin_function_signature`, `tx_succeeded`.

### No Stale Columns

No `has_override`, `override_event_type`, `override_decoded_log` anywhere in the chain.

---

## Phase 6: Schema.yml

All 4 layers have schema.yml. `additional_chain_metadata` documented in all Bronze, Silver, and Gold schema.yml with chain-specific context.

### Gold Transactions Schema.yml Drift (P2)

The Gold transactions schema.yml lists ~45 columns but the SQL only outputs 24. Phantom columns in schema.yml not in Gold SQL:

| Category | Phantom Columns |
|----------|----------------|
| Bronze-only columns | `value_precise`, `tx_fee_precise`, `nonce`, `gas_limit`, `cumulative_gas_used`, `receipt_contract_address` |
| Pre-refactor individual columns | `blob_versioned_hashes`, `max_fee_per_blob_gas`, `blob_gas_used`, `blob_gas_price` |
| Signature fields (Goldsky doesn't provide) | `y_parity`, `access_list`, `authorization_list`, `r`, `s`, `v` |
| Never existed | `fallback_price`, `l1_transaction_metadata` |
| Pipeline columns not in slim Gold | `vm_type`, `source_system`, `updated_at` |

The schema.yml was not updated when Gold transactions was refactored to the 24-column slim schema.

### Tests

| Test | Present? |
|------|----------|
| Gold `equal_rowcount` vs Bronze (blocks, transactions) | Yes |
| Gold `equal_rowcount` vs Silver (events, traces) | Yes |
| Bronze `equal_rowcount` vs RAW (blocks, transactions, traces) | Yes |
| Bronze `timestamp_range_match` vs RAW (all 4) | Yes |
| Silver `unique_combination_of_columns` (events) | Yes |
| Silver `timestamp_range_match` vs Bronze (events, traces) | Yes |
| Gold `compare_to_legacy` (all 4, disabled by default) | Yes |

---

## Phase 7: Project Config + Seeds

- **dbt_project.yml:** `enabled: true`, `fact_types: ["blocks", "events", "traces", "transactions"]`
- **Chain seed:** layer-1, smart-contracts, chain_id 999, HYPE/18
- **Protocol contracts:** 9 entries (USDT, USDC x2, USDH, feUSD, USDe, USDXL, USDHL, CCTP MessageTransmitter)

### Missing Protocols (P1)

Two `protocol_code` values in `protocol_contracts_seed.csv` do NOT exist in `protocols_seed.csv`:

| protocol_code | Contracts | Needed For |
|--------------|-----------|------------|
| `hyperevm` | USDH, feUSD, USDXL (3 contracts) | HyperEVM-native stablecoins |
| `felix` | USDHL (1 contract) | Felix team fiat-backed stablecoin |

Existing protocol_codes verified: `tether` (line 236), `circle` (line 470), `ethena` (line 50) — all present.

---

## Phase 8: Cross-Chain Consistency (vs Berachain Reference)

| Area | Berachain | HyperEVM | Justified? |
|------|-----------|----------|-----------|
| Bronze TX `additional_chain_metadata` | `l1_settlement_data` + `blobs` | Same structure | YES — identical Goldsky superset |
| Bronze TX `receipt_contract_address` | Not in hash (phantom column) | In hash + output (real column) | YES — HyperEVM parquet provides it |
| Bronze blocks blob_gas fields | Real data (from parquet) | Not available (NULL-padded in Gold) | YES — Goldsky parquet schema differs |
| Bronze blocks `withdrawals` | Real data (from parquet) | Not available (NULL-padded in Gold) | YES — Goldsky parquet schema differs |
| Bronze events bad tx filter | None | Excludes 2 known bad tx hashes | YES — HyperEVM data quality issue |
| Silver events architecture | Simple tx addr JOIN | Three-source UNION + tx addr JOIN | YES — HyperEVM backfill/missing gap-fill |
| Silver blocks/transactions | Both deprecated | Both deprecated | YES — consistent |
| Silver traces | No traces (Berachain has no traces) | Active (tx addr enrichment) | YES — HyperEVM has traces data |
| Gold TX 24-col schema | Matches | Matches | YES |
| Gold events schema | Matches | Matches | YES |
| Gold blocks builder columns | Hardcoded defaults | Hardcoded defaults | YES — no MEV on either chain |

No unjustified differences.

---

## Issues

| Sev | Issue | Detail |
|-----|-------|--------|
| ~~P1~~ | **Missing protocols in protocols_seed.csv.** `hyperevm` and `felix` protocol_codes not in `protocols_seed.csv`. **Fixed** — added both to protocols_seed.csv. |
| ~~P2 (Doc)~~ | **Gold transactions schema.yml massive drift.** Listed ~45 columns but SQL outputs 24. **Fixed** — synced schema.yml to 24-column slim schema. |
| P2 (Info) | **No true data gaps.** All 25 legacy models traced to Goldsky parquet sources already captured in Gold. Bottleneck for metrics parity is decoded events layer, not core pipeline. | Informational |
| P2 (Info) | **Well-architected data quality gap-fill.** Three-source UNION (main + backfill 81M rows + missing 133K rows) with priority-based deduplication. Incremental-safe: backfill/missing only processed on `--full-refresh`. | Informational |

---

*Generated by `/validate-final-chain-migration HyperEVM`*
