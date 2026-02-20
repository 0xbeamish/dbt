# Chain Migration Validation Report: Ink

## Summary
- **Chain:** Ink (chain_id 57073)
- **Provider:** Goldsky
- **Chain Type:** OP Stack L2 (settlement on Ethereum)
- **Migration Date:** 2026-02-11 (original), 2026-02-18 (God PR re-validation)
- **Validator:** @chrisrogers (original), Claude (re-validation)
- **Reference Chain:** Unichain (Goldsky OP Stack L2)
- **Status:** PASS

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 0. Orientation | PASS | Goldsky OP Stack L2. 4 fact types. Silver active for events+traces (tx enrichment). |
| 1. Legacy Completeness | PASS | 12 legacy models traced — all derivations. No true data gaps. |
| 2. RAW Layer | PASS | No forbidden patterns. Phantom columns (reward_type, trace_id) correctly removed from traces. |
| 3. Bronze Layer | PASS | `additional_chain_metadata` correct: transactions pack `l1_settlement_data` (7 fields) + `blobs` (1 field); blocks/events/traces = NULL. No stale override columns. |
| 4. Silver Layer | PASS | Events + traces ACTIVE (tx addr enrichment via LEFT JOIN). Blocks + transactions DEPRECATED. Hash chaining correct. `additional_chain_metadata` passthrough correct. |
| 5. Gold Layer | PASS | All 4 models have correct config. Transactions 24-column slim schema. `l1_fee` extracted from `additional_chain_metadata:l1_settlement_data:l1_fee::float`. |
| 6. Schema.yml | PASS | All 4 layers present. Tests defined. ~~Silver schema.yml said "INNER JOIN" but SQL uses LEFT JOIN (7 occurrences). **Fixed.**~~ |
| 7. Project Config | PASS | `enabled: true`, `fact_types: ["blocks", "events", "transactions", "traces"]`. Chain seed correct. |
| 8. Cross-Chain Consistency | PASS | Full parity with Unichain across all layers. Only justified differences (chain name, error field availability). |

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Legacy Model Inventory

12 legacy models found across `models/staging/ink/` (11) and `models/projects/ink/core/` (1).

**All 12 are derivations — no true data gaps.**

| Legacy Model | Ultimate Source | Classification | Nextgen Placement |
|---|---|---|---|
| `fact_ink_events` | Goldsky `raw_ink_logs_parquet` | Derivation | Gold events (same source) |
| `fact_ink_transactions` | Goldsky `raw_ink_transactions_parquet` | Derivation | Gold transactions (same source) |
| `fact_ink_decoded_events` | `fact_ink_events` → decoded | Derivation | Decoded events layer (post-Gold) |
| `fact_ink_token_transfers` | `fact_ink_decoded_events` → Transfer filter | Derivation | Decoded events layer (post-Gold) |
| `fact_ink_fundamental_metrics` | `fact_ink_transactions` → aggregated | Derivation | Analytics/metrics layer |
| `fact_ink_daily_dex_volumes` | Dune `DEX_VOLUMES.trades` (external) | Derivation | External source / analytics layer |
| `fact_ink_l1_bridge_transfers` | `fact_ethereum_decoded_events` (cross-chain) | Derivation | Cross-chain pipeline |
| `fact_ink_l2_bridge_transfers` | `fact_ink_decoded_events` → bridge filter | Derivation | Decoded events layer (post-Gold) |
| `fact_ink_bridge_complete_transfers` | L1 + L2 bridge transfers combined | Derivation | Bridge workflow (post-Gold) |
| `fact_ink_bridge_flows` | `fact_ink_bridge_complete_transfers` → aggregated | Derivation | Bridge workflow (post-Gold) |
| `fact_ink_bridge_transfers` | Complete transfers + L1 decoded | Derivation | Bridge workflow (post-Gold) |
| `ez_ink_metrics` | fundamental_metrics + dex_volumes + TVL | Derivation | Analytics/metrics layer |

**Dependency chain for metrics parity:** Gold → decoded events (bottleneck) → token transfers / bridge / DEX → metrics layer.

---

## Phase 2: RAW Layer Validation

| Check | Status |
|-------|--------|
| `null::` (NULL padding) | CLEAN — not found |
| `lower()` | CLEAN — not found |
| `::date as` / `md5(` / `concat_ws` (computed columns) | CLEAN — not found |
| Phantom column handling | `reward_type` and `trace_id` removed from traces with comments |
| `block_timestamp` format | `::timestamp_ntz` — correct for Ink Goldsky |
| Blocks field naming | `parquet_raw:number`, `parquet_raw:hash` — correct per Goldsky convention |

**RAW column counts:**
- Blocks: 20 columns (18 parquet + 2 audit)
- Transactions: 29 columns (27 parquet + 2 audit) — includes 7 L1 fee fields + `max_fee_per_blob_gas`
- Events: 12 columns (10 parquet + 2 audit)
- Traces: 20 columns (18 parquet + 2 audit) — `reward_type` and `trace_id` excluded as phantom

---

## Phase 3: Bronze Layer Validation

### `additional_chain_metadata` Assessment

| Fact Type | Expression | Domains | Correct? |
|-----------|-----------|---------|----------|
| blocks | `null::variant` | None | YES — no chain-specific block fields |
| transactions | `object_construct_keep_null(...)` | `l1_settlement_data` (7 fields), `blobs` (1 field) | YES — OP Stack L2 with full L1 fee decomposition |
| events | `null::variant` | None | YES — no chain-specific event fields |
| traces | `null::variant` | None | YES — no chain-specific trace fields |

**`l1_settlement_data` fields (transactions):**
- `l1_fee` (total L1 data posting fee) — converted via `goldsky_hex_to_number`
- `l1_gas_used` — converted
- `l1_gas_price` — converted
- `l1_fee_scalar` — converted
- `l1_blob_base_fee` — converted
- `l1_blob_base_fee_scalar` — raw from receipt (already numeric)
- `l1_base_fee_scalar` — raw from receipt (already numeric)

**`blobs` fields (transactions):**
- `max_fee_per_blob_gas` — converted

### Standard Transformations

| Transformation | blocks | transactions | events | traces |
|----------------|--------|-------------|--------|--------|
| LOWER() on addresses | miner | from, to, receipt_contract | contract, tx_hash | from, to, tx_hash |
| block_date | YES | YES | YES | YES |
| Chain metadata cross join | YES | YES | YES | YES |
| source_row_hash (md5) | YES (6 fields) | YES (21 fields) | YES (6 fields) | YES (8 fields) |
| source_unique_id | YES | YES | YES | YES |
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

| Model | Status | Join Type | Enrichment |
|-------|--------|-----------|------------|
| silver_ink_blocks | DEPRECATED (`enabled=false`) | N/A | N/A |
| silver_ink_transactions | DEPRECATED (`enabled=false`) | N/A | N/A |
| silver_ink_events | ACTIVE | LEFT JOIN to bronze_transactions | tx_from_address, tx_to_address, origin_function_signature, tx_succeeded |
| silver_ink_traces | ACTIVE | LEFT JOIN to bronze_transactions | tx_from_address, tx_to_address, origin_function_signature, tx_succeeded |

**`additional_chain_metadata` passthrough:**
- Events: `e.additional_chain_metadata` — correct passthrough from Bronze
- Traces: `t.additional_chain_metadata` — correct passthrough from Bronze

**Hash chaining (both events and traces):**
```sql
md5(concat_ws('|',
    e.source_row_hash,  -- Bronze hash chained
    coalesce(lower(t.to_address), ''),
    coalesce(lower(t.from_address), ''),
    coalesce(t.origin_function_signature, ''),
    coalesce(t.tx_succeeded::varchar, '')
))
```
Correct — chains Bronze hash, does not re-serialize VARIANT.

---

## Phase 5: Gold Layer Validation

### Configuration

| Model | materialized | incremental_strategy | cluster_by | warehouse | pre_hook |
|-------|-------------|---------------------|-----------|-----------|----------|
| gold_ink_blocks | incremental | merge | block_date | NEXTGEN_INK_SMALL | dynamic_warehouse_prehook |
| gold_ink_transactions | incremental | merge | block_date | NEXTGEN_INK_SMALL | dynamic_warehouse_prehook |
| gold_ink_events | incremental | merge | block_date | NEXTGEN_INK_SMALL | dynamic_warehouse_prehook |
| gold_ink_traces | incremental | merge | block_date | NEXTGEN_INK_SMALL | dynamic_warehouse_prehook |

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

`l1_fee` extraction: `additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee` — correct.

### Gold Data Flow

| Model | Source | Reason |
|-------|--------|--------|
| gold_ink_blocks | bronze_ink_blocks | Silver deprecated |
| gold_ink_transactions | bronze_ink_transactions | Silver deprecated |
| gold_ink_events | silver_ink_events | TX addr enrichment needed |
| gold_ink_traces | silver_ink_traces | TX addr enrichment needed |

### Gold Blocks — NULL-Padded Columns (8)
mix_hash, blob_gas_used, excess_blob_gas, uncle_blocks, receipts_root, parent_beacon_block_root, withdrawals, requests_hash — all appropriately NULL-padded for Ink.

---

## Phase 6: Schema.yml Validation

| Layer | File | Tests | `additional_chain_metadata` Documented |
|-------|------|-------|---------------------------------------|
| RAW | YES | unique_combination, not_null | N/A (not in RAW) |
| Bronze | YES | equal_rowcount, timestamp_range_match, FK | YES — blocks/events/traces: NULL; transactions: l1_settlement_data + blobs |
| Silver | YES | timestamp_range_match, FK | YES — passthrough documented |
| Gold | YES | equal_rowcount, compare_to_legacy, FK | YES — all 4 models |

### Gold Schema.yml Column Counts

| Model | SQL Columns | Schema.yml Columns | Match? |
|-------|------------|-------------------|--------|
| gold_ink_blocks | 41 | 41 | YES |
| gold_ink_transactions | 24 | 24 | YES |
| gold_ink_events | 27 | 27 | YES |
| gold_ink_traces | 34 | 34 | YES |

---

## Phase 7: Project Config + Seeds

| Check | Status |
|-------|--------|
| dbt_project.yml `enabled` | `true` |
| dbt_project.yml `fact_types` | `["blocks", "events", "transactions", "traces"]` — all 4 |
| Chain seed | chain_id 57073, ETH/18, layer-2, op-stack, settlement_chain_id=1, da_layer=ethereum |
| Protocol contracts | None in seed (addresses documented for future specialty model migration) |

---

## Phase 8: Cross-Chain Consistency (vs Unichain)

Full comparison against Unichain (closest OP Stack Goldsky peer):

| Component | Finding | Status |
|-----------|---------|--------|
| Bronze TX — `additional_chain_metadata` structure | Identical: `l1_settlement_data` (7 fields) + `blobs` (1 field) | CONSISTENT |
| Bronze TX — hash field set | Same 21 fields in same order | CONSISTENT |
| Gold TX — 24-column schema | Identical column selection and order | CONSISTENT |
| Gold TX — `l1_fee` extraction | Same expression: `additional_chain_metadata:l1_settlement_data:l1_fee::float` | CONSISTENT |
| Silver events — TX join pattern | Both LEFT JOIN on tx_hash + block_number | CONSISTENT |
| Silver events — hash recomputation | Same hash chaining pattern | CONSISTENT |
| Bronze traces — trace_index | Both ROW_NUMBER with JSON sort | CONSISTENT |
| Bronze traces — phantom columns | Both remove `reward_type` | CONSISTENT |
| Bronze traces — error_reason | Ink extracts `error` field; Unichain marks as phantom | JUSTIFIED — different Goldsky parquet schemas per chain |

---

## Findings

| Sev | Issue | Status |
|-----|-------|--------|
| ~~P2 (Doc)~~ | **Silver schema.yml "INNER JOIN" → "LEFT JOIN".** 7 occurrences across traces + events model/column descriptions said "INNER JOIN" but SQL uses LEFT JOIN. **Fixed.** |
| P2 (Info) | **No true data gaps.** All 12 legacy models traced — all derivations of data already in Gold or external sources (Dune DEX, Ethereum cross-chain). Bottleneck for metrics parity is decoded events layer. |
| P2 (Info) | **No protocol contracts in seed.** 5 addresses documented in original report for future specialty model migration (Superchain bridge, Tydro lending, USDT0/OFT). |
| P2 (Info) | **Traces error_reason field.** Ink extracts `error` from Goldsky parquet while Unichain marks it phantom. Both are correct for their respective parquet schemas — Goldsky provides different field sets per chain. |
