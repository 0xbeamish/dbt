# Chain Migration Validation Report: Tempo

## Summary
- **Chain:** Tempo (chain_id 4217)
- **Provider:** Goldsky
- **Chain Type:** L1 (EVM, Reth-based — Stripe/Paradigm payments chain)
- **Migration Date:** 2026-02-05 (original), 2026-02-18 (God PR re-validation)
- **Validator:** Claude Code (original), Claude (re-validation)
- **Reference Chain:** HyperEVM (Goldsky L1)
- **Status:** PASS

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 0. Orientation | PASS | Goldsky L1, EVM (Reth-based). 3 fact types (blocks, events, transactions — no traces). Special TIP-20 transfer enrichment pattern. |
| 1. Legacy Completeness | PASS | New chain — no legacy models exist. |
| 2. RAW Layer | PASS | No forbidden patterns. 4 RAW models (blocks, events, transactions, tip20_transfers). |
| 3. Bronze Layer | PASS | `additional_chain_metadata` correct: blocks=NULL, transactions=`l1_settlement_data`+`blobs`, events=NULL. TIP-20 decoded data created in separate Bronze model. No stale override columns at Gold level. |
| 4. Silver Layer | PASS | Blocks + transactions DEPRECATED. Events ACTIVE (tx addr enrichment + TIP-20 decoded data via LEFT JOIN). `additional_chain_metadata` correctly constructed via IFF. |
| 5. Gold Layer | PASS | All 3 models have correct config. Transactions 24-column slim schema. `l1_fee` extracted from `additional_chain_metadata`. Events 27 columns from Silver. |
| 6. Schema.yml | PASS | All 4 layers present. Column counts match SQL. Tests defined. |
| 7. Project Config | PASS | `enabled: true`, `fact_types: ["blocks", "events", "transactions"]`. No protocol contracts (new chain). |
| 8. Cross-Chain Consistency | PASS | Full parity with HyperEVM across blocks/transactions. Only justified differences (Tempo has TIP-20 decoded data in events, HyperEVM has backfill/missing events). |

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Legacy Model Inventory

**No legacy models exist.** Tempo is a new chain with no `models/staging/tempo/` or `models/projects/tempo/` directories.

**No data gaps. No derivations to trace.** The nextgen pipeline is the first implementation for this chain.

---

## Phase 2: RAW Layer Validation

| Check | Status |
|-------|--------|
| `null::` (NULL padding) | CLEAN — not found |
| `lower()` | CLEAN — not found (only in comments) |
| `::date as` / `md5(` / `concat_ws` (computed columns) | CLEAN — not found |
| `block_timestamp` format | `::timestamp_ntz` — correct for Goldsky |
| Blocks field naming | `parquet_raw:number`, `parquet_raw:hash` — correct per Goldsky convention |

**RAW column counts:**
- Blocks: 22 columns (20 source + 2 audit) — includes `total_difficulty`, `withdrawals_root`; no `receipts_root`
- Transactions: 28 columns (26 source + 2 audit) — includes 5 L1 fee receipt fields + `max_fee_per_blob_gas`
- Events: 12 columns (10 source + 2 audit) — minimal Goldsky log schema
- TIP-20 Transfers: 13 columns (11 source + 2 audit) — `sender`, `recipient`, `amount`, `contract_address`

**RAW Sources:** 4 Goldsky parquet tables defined in `tempo_sources.yml`:
- `raw_tempo_blocks_parquet`
- `raw_tempo_transactions_parquet`
- `raw_tempo_logs_parquet`
- `raw_tempo_tip20_transfers_parquet`

---

## Phase 3: Bronze Layer Validation

### `additional_chain_metadata` Assessment

| Fact Type | Expression | Domains | Correct? |
|-----------|-----------|---------|----------|
| blocks | `null::variant` | None | YES — no chain-specific block fields |
| transactions | `object_construct_keep_null(...)` | `l1_settlement_data` (5 fields), `blobs` (1 field) | YES — matches Goldsky L1 pattern (fields will be NULL for L1 chain) |
| events | `null::variant` | None | YES — TIP-20 data added in Silver, not Bronze |
| tip20_transfers | `object_construct_keep_null(...)` | `decoded_event_data` (event_type, decoded_log) | Builds `additional_chain_metadata` directly — Silver consumes via COALESCE |

**`l1_settlement_data` fields (transactions):**
- `l1_fee` — converted via `goldsky_hex_to_number` (NULL for L1)
- `l1_gas_used` — converted (NULL for L1)
- `l1_gas_price` — converted (NULL for L1)
- `l1_fee_scalar` — converted (NULL for L1)
- `l1_blob_base_fee` — converted (NULL for L1)

**`blobs` fields (transactions):**
- `max_fee_per_blob_gas` — converted (NULL for L1)

**Note:** Tempo is classified as L1 in chain seed. The `l1_settlement_data` domain is packed with all-NULL fields from the Goldsky parquet. This is the same pattern as Berachain and Monad — functionally benign, Gold `l1_fee` correctly returns NULL.

### Standard Transformations

| Transformation | blocks | transactions | events | tip20_transfers |
|----------------|--------|-------------|--------|-----------------|
| LOWER() on addresses | miner | from, to, receipt_contract | contract, tx_hash | contract, sender, recipient, tx_hash |
| block_date | YES | YES | YES | YES |
| Chain metadata cross join | YES | YES | YES | NO (deferred) |
| source_row_hash (md5) | YES (6 fields) | YES (19 fields) | YES (6 fields) | YES (4 fields) |
| source_unique_id | YES | YES | YES | N/A |
| `additional_chain_metadata` NOT in hash | YES | YES | YES | N/A |

### Override Columns
No `has_override`, `override_event_type`, or `override_decoded_log` anywhere in Tempo models. The old `override_decoded_log` intermediate column in `bronze_tempo_tip20_transfers` has been replaced — Bronze now builds `additional_chain_metadata` directly (matching the Optimism genesis pattern). Silver consumes via `COALESCE(tip20.additional_chain_metadata, e.additional_chain_metadata)`. CLEAN.

### Unique Keys

| Table | Expected | Actual | Match? |
|-------|----------|--------|--------|
| blocks | `"block_number"` | `"block_number"` | YES |
| transactions | `"transaction_hash"` | `"transaction_hash"` | YES |
| events | `["transaction_hash", "event_index"]` | `["transaction_hash", "event_index"]` | YES |
| tip20_transfers | `["transaction_hash", "event_index"]` | `["transaction_hash", "event_index"]` | YES |

---

## Phase 4: Silver Layer Validation

| Model | Status | Join Type | Enrichment |
|-------|--------|-----------|------------|
| silver_tempo_blocks | DEPRECATED (`enabled=false`) | N/A | N/A |
| silver_tempo_transactions | DEPRECATED (`enabled=false`) | N/A | N/A |
| silver_tempo_events | ACTIVE | LEFT JOIN to bronze_transactions + LEFT JOIN to bronze_tip20_transfers | tx_from_address, tx_to_address, origin_function_signature, tx_succeeded + TIP-20 decoded data |

**`additional_chain_metadata` assembly (Silver events):**
```sql
coalesce(tip20.additional_chain_metadata, e.additional_chain_metadata) as additional_chain_metadata
```
- Bronze tip20 model builds `additional_chain_metadata` directly with `decoded_event_data` domain (event_type='tip20_transfer', decoded_log={from, to, value})
- Silver uses COALESCE: tip20 metadata takes precedence over base event metadata (NULL for Tempo events at Bronze)
- No IFF conditional, no repacking — structure built once at Bronze, passed through at Silver
- Matches the Optimism genesis pattern where Bronze builds `additional_chain_metadata` directly

**Hash chaining (Silver events):**
```sql
md5(concat_ws('|',
    e.source_row_hash,  -- Bronze hash chained
    coalesce(lower(t.to_address), ''),
    coalesce(lower(t.from_address), ''),
    coalesce(t.origin_function_signature, ''),
    coalesce(t.tx_succeeded::varchar, ''),
    coalesce(tip20.source_row_hash, '')  -- Hash chain from Bronze TIP-20
))
```
Correct — chains Bronze hash, includes TIP-20 Bronze hash (avoids JSON serialization of VARIANT).

---

## Phase 5: Gold Layer Validation

### Configuration

| Model | materialized | incremental_strategy | cluster_by | warehouse | pre_hook |
|-------|-------------|---------------------|-----------|-----------|----------|
| gold_tempo_blocks | incremental | merge | block_date | NEXTGEN_TEMPO_SMALL | dynamic_warehouse_prehook(SMALL, XL) |
| gold_tempo_transactions | incremental | merge | block_date | NEXTGEN_TEMPO_SMALL | dynamic_warehouse_prehook(SMALL, XL) |
| gold_tempo_events | incremental | merge | block_date | NEXTGEN_TEMPO_SMALL | dynamic_warehouse_prehook(SMALL, XL) |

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
| gold_tempo_blocks | bronze_tempo_blocks | Silver deprecated |
| gold_tempo_transactions | bronze_tempo_transactions | Silver deprecated |
| gold_tempo_events | silver_tempo_events | TX addr enrichment + TIP-20 decoded data needed |

### Gold Blocks — NULL-Padded Columns (8)
mix_hash, blob_gas_used, excess_blob_gas, uncle_blocks, receipts_root, parent_beacon_block_root, withdrawals, requests_hash — all appropriately NULL-padded. Builder fields hardcoded to defaults (Unknown/Non-Censoring/Block Proposer).

**Note:** Tempo provides `total_difficulty`, `withdrawals_root`, `nonce` as real data from Goldsky parquet — these are NOT NULL-padded.

---

## Phase 6: Schema.yml Validation

| Layer | File | Tests | `additional_chain_metadata` Documented |
|-------|------|-------|---------------------------------------|
| RAW | YES | unique_combination, not_null | N/A (not in RAW) |
| Bronze | YES | equal_rowcount (4), timestamp_range_match (4), FK | YES — blocks: NULL; transactions: l1_settlement_data + blobs; events: NULL (TIP-20 in Silver); tip20_transfers: override_decoded_log |
| Silver | YES | timestamp_range_match (events) | YES — decoded_event_data domain documented |
| Gold | YES | equal_rowcount (3), FK | YES — blocks: NULL; transactions: l1_settlement_data; events: decoded_event_data |

### Gold Schema.yml Column Counts

| Model | SQL Columns | Schema.yml Columns | Match? |
|-------|------------|-------------------|--------|
| gold_tempo_blocks | 41 | 41 | YES |
| gold_tempo_transactions | 24 | 24 | YES |
| gold_tempo_events | 27 | 27 | YES |

---

## Phase 7: Project Config + Seeds

| Check | Status |
|-------|--------|
| dbt_project.yml `enabled` | `true` |
| dbt_project.yml `fact_types` | `["blocks", "events", "transactions"]` — 3 (no traces) |
| Chain seed | chain_id 4217, USD/18, layer-1, smart-contracts, Hypercore VM |
| Protocol contracts | None in seed (new chain) |

---

## Phase 8: Cross-Chain Consistency (vs HyperEVM)

Full comparison against HyperEVM (Goldsky L1 reference):

### Bronze Layer

| Component | Finding | Status |
|-----------|---------|--------|
| Bronze TX — `additional_chain_metadata` structure | Identical: `l1_settlement_data` (5 fields) + `blobs` (1 field) | CONSISTENT |
| Bronze TX — hash field set | Same 19 fields | CONSISTENT |
| Bronze TX — output columns | Identical 34 columns | CONSISTENT |
| Bronze blocks — core fields | ~95% match. Tempo has `total_difficulty`; HyperEVM has `receipts_root` | JUSTIFIED — Goldsky parquet schema differences |
| Bronze blocks — `additional_chain_metadata` | Both `null::variant` | CONSISTENT |
| Bronze events — output columns | Identical core schema | CONSISTENT |
| Bronze events — data quality | HyperEVM filters 2 bad tx hashes; Tempo has none | JUSTIFIED |

### Silver Layer

| Component | Finding | Status |
|-----------|---------|--------|
| Silver events — TX join | Both LEFT JOIN on tx_hash + block_number | CONSISTENT |
| Silver events — hash chaining | Same Bronze-hash-chaining pattern | CONSISTENT |
| Silver events — TIP-20 join | Tempo-only: LEFT JOIN to bronze_tip20_transfers | JUSTIFIED — Tempo-specific |
| Silver events — backfill/missing | HyperEVM-only: UNION ALL on full refresh | JUSTIFIED — HyperEVM-specific |
| Silver transactions | Both DEPRECATED | CONSISTENT |

### Gold Layer

| Component | Finding | Status |
|-----------|---------|--------|
| Gold TX — 24-column schema | Identical column selection and order | CONSISTENT |
| Gold TX — `l1_fee` extraction | Same expression: `additional_chain_metadata:l1_settlement_data:l1_fee::float` | CONSISTENT |
| Gold events — base schema | Identical 27 columns | CONSISTENT |
| Gold events — `additional_chain_metadata` | Tempo: `decoded_event_data` domain for TIP-20; HyperEVM: NULL | JUSTIFIED — Tempo-specific |
| Gold blocks — NULL padding | Both NULL-pad 8 fields; minor parquet differences (total_difficulty, receipts_root) | JUSTIFIED |

---

## TIP-20 Decoded Event Pattern

### Architecture

Tempo's TIP-20 is an enshrined stablecoin token standard with pre-decoded transfer data available in a separate Goldsky parquet source. The implementation uses the `additional_chain_metadata:decoded_event_data` domain.

This follows the **LEFT JOIN enrichment pattern**: TIP-20 data enriches existing events (the event already exists in bronze_events; tip20 provides supplementary decoded data). Contrast with Optimism's **UNION ALL tack-in pattern** where genesis events are entirely new synthetic rows.

Both patterns build `additional_chain_metadata` directly at Bronze — the structure is created once at the source and passed through, never repacked at a later layer.

### Data Flow

```
RAW: raw_tempo_tip20_transfers (separate Goldsky parquet source)
  ↓
Bronze: bronze_tempo_tip20_transfers (builds additional_chain_metadata directly with decoded_event_data domain)
  ↓
Silver: silver_tempo_events (LEFT JOIN: COALESCE attaches tip20 metadata to matching events)
  ↓
Gold: gold_tempo_events (passthrough)
```

### Two Pre-Decode Patterns

| Pattern | Example | How Bronze builds metadata | How Silver consumes |
|---------|---------|---------------------------|---------------------|
| **LEFT JOIN enrichment** | Tempo TIP-20 | Bronze tip20 model builds `additional_chain_metadata` | `COALESCE(tip20.additional_chain_metadata, e.additional_chain_metadata)` |
| **UNION ALL tack-in** | Optimism genesis | Bronze genesis model builds `additional_chain_metadata` as part of complete synthetic row | Silver UNIONs ALL genesis rows with regular events (passthrough) |

Both produce the same `decoded_event_data` domain structure. The unified decoded events layer consumes them identically.

### Access Pattern
```sql
-- Check for pre-decoded events (TIP-20 or genesis)
additional_chain_metadata:decoded_event_data:event_type::varchar  -- 'tip20_transfer', 'genesis_transfer', etc.

-- Access decoded transfer data (same keys regardless of source pattern)
additional_chain_metadata:decoded_event_data:decoded_log:from::varchar
additional_chain_metadata:decoded_event_data:decoded_log:to::varchar
additional_chain_metadata:decoded_event_data:decoded_log:value::number
```

---

## Findings

| Sev | Issue | Status |
|-----|-------|--------|
| ~~P2 (Doc)~~ | **RAW transactions comment mislabeling.** Line 58 said "Tempo is an L2" — chain seed correctly says `layer-1`. **Fixed.** |
| ~~P2 (Doc)~~ | **Silver schema.yml comment inconsistency.** Said "inner join filtering" but SQL uses LEFT JOIN. **Fixed.** |
| ~~P2 (Doc)~~ | **Bronze tip20_transfers schema.yml drift.** Only 1 of 16 columns documented. **Fixed** — all 16 columns now documented. |
| ~~P2 (Doc)~~ | **Old report referenced "Hypercore VM".** Web-verified: Tempo is EVM (Reth-based L1, Stripe/Paradigm). Hypercore is Hyperliquid's VM, not Tempo's. **Fixed.** |
| P2 (Info) | **No traces.** Goldsky does not provide traces parquet for Tempo. `fact_types` correctly lists 3 types (blocks, events, transactions). |
| P2 (Info) | **No protocol contracts in seed.** New chain — no stablecoins or tokens added yet. |
| P2 (Info) | **Unnecessary `l1_settlement_data` domain packing.** Since Tempo is L1, all fields in `l1_settlement_data` and `blobs` domains are NULL. Same pattern as Berachain, Monad. Functionally benign — Gold `l1_fee` correctly returns NULL. |
| ~~P2 (Info)~~ | **TIP-20 decoded data pattern refined.** Old `override_decoded_log` intermediate column eliminated. Bronze now builds `additional_chain_metadata` directly (matching Optimism genesis pattern). Silver uses `COALESCE` instead of `IFF` + repacking. **Updated 2026-02-19.** |
