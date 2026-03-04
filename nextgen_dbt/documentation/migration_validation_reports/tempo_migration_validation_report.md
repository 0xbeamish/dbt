# Chain Migration Validation Report: Tempo

## Summary
- **Chain:** Tempo (chain_id 4217)
- **Provider:** Goldsky
- **Chain Type:** L1 (EVM, Reth-based -- Stripe/Paradigm payments chain)
- **Migration Date:** 2026-02-05 (original), 2026-02-18 (God PR re-validation)
- **Re-validation Date:** 2026-03-04 (final-pass validation, post-blocks-schema-refactor)
- **Validator:** Claude Code (original), Claude (re-validation), Claude Opus 4.6 (final-pass)
- **Reference Chain:** Ink (Goldsky OP Stack, structural reference), Linea (Goldsky ZK, `additional_chain_metadata` pattern reference)
- **Status:** PASS (7 stale documentation items corrected)

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 0. Orientation | PASS | Goldsky L1, EVM (Reth-based). 3 fact types (blocks, events, transactions -- no traces). Special TIP-20 transfer enrichment pattern. |
| 1. Legacy Completeness | PASS | No `models/staging/tempo/` or `models/projects/tempo/` directories. Related `tempo_andantino` testnet models exist (11 models) -- all derivations, no data gaps. |
| 2. RAW Layer | PASS | No forbidden patterns. 4 RAW models (blocks, events, transactions, tip20_transfers). |
| 3. Bronze Layer | PASS | `additional_chain_metadata` correct: blocks=`consensus` domain (4 fields), transactions=`l1_settlement_data`+`blobs`, events=NULL. TIP-20 decoded data created in separate Bronze model. No stale override columns. |
| 4. Silver Layer | PASS | Blocks + transactions DEPRECATED. Events ACTIVE (tx addr enrichment + TIP-20 decoded data via LEFT JOIN). `additional_chain_metadata` correctly assembled via COALESCE. |
| 5. Gold Layer | PASS | All 3 models use `gold_columns()` macro. Transactions 24-column slim schema with `additional_chain_metadata` VARIANT passthrough. Events 27 columns from Silver. Blocks 26 columns from Bronze. |
| 6. Schema.yml | PASS | All 4 layers present. Column counts match SQL. Tests defined. |
| 7. Project Config | PASS | Chain config in `dbt_project.yml`. `evm_chains_config` has `enabled: false`, `fact_types: ["blocks", "events", "transactions"]`. Chain seed: chain_id 4217, USD/18, layer-1, reth. No protocol contracts (new chain). |
| 8. Cross-Chain Consistency | PASS | Consistent with Goldsky L1 pattern across blocks/transactions. Only justified differences (Tempo has TIP-20 decoded data in events, `consensus` domain in blocks). |

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Legacy Model Inventory

**No `models/staging/tempo/` or `models/projects/tempo/` directories exist.** The nextgen pipeline is the first implementation for the `tempo` mainnet chain.

**Related testnet models exist under `tempo_andantino`:**

| Legacy Model | Source | Classification |
|---|---|---|
| `fact_tempo_andantino_blocks` | `clean_goldsky_blocks("tempo_andantino")` macro | Derivation -- same Goldsky blocks data |
| `fact_tempo_andantino_transactions` | `clean_goldsky_transactions("tempo_andantino")` macro | Derivation -- same Goldsky transactions data |
| `fact_tempo_andantino_events` | `clean_goldsky_events_v2("tempo_andantino")` macro | Derivation -- same Goldsky events data |
| `fact_tempo_andantino_decoded_events` | `decode_artemis_events("tempo_andantino")` macro | Derivation -- decoded events layer |
| `fact_tempo_andantino_token_transfers` | `token_transfer_events("tempo_andantino")` macro | Derivation -- decoded Transfer events |
| `fact_tempo_andantino_tip20_transfers` | RAW tip20 parquet + JOINs to `fact_tempo_andantino_transfers` + `fact_tempo_new_tokens` | Derivation -- TIP-20 enrichment (uses hardcoded prod refs) |
| `fact_tempo_andantino_new_tokens` | `fact_tempo_andantino_decoded_events` (TokenCreated events) | Derivation -- decoded events layer |
| `fact_tempo_andantino_address_balances` | `evm_address_balances("tempo_andantino")` macro | Derivation -- computed from events/traces |
| `fact_tempo_andantino_address_credits` | `evm_address_credits("tempo_andantino")` macro | Derivation -- computed from events/traces |
| `fact_tempo_andantino_address_debits` | `evm_address_debits("tempo_andantino")` macro | Derivation -- computed from events/traces |
| `fact_tempo_andantino_fundamental_metrics` | Aggregations of transactions + blocks | Derivation -- metrics layer |
| `ez_tempo_andantino_metrics` | Aggregation of fundamental_metrics + new_tokens | Derivation -- metrics layer |

**Source tracing result:** All 12 legacy `tempo_andantino` models are derivations. They ultimately read from the same Goldsky parquet sources (blocks, transactions, logs, tip20_transfers) that the nextgen pipeline processes. The core data is fully captured in nextgen Gold. The specialty models (decoded events, token transfers, metrics) depend on the decoded events layer, not the core pipeline.

**No true data gaps.**

---

## Phase 2: RAW Layer Validation

| Check | Status |
|-------|--------|
| `null::` (NULL padding) | CLEAN -- not found |
| `lower()` | CLEAN -- not found (only in comments) |
| `::date as` / `md5(` / `concat_ws` (computed columns) | CLEAN -- not found |
| `block_timestamp` format | `::timestamp_ntz` -- correct for Goldsky |
| Blocks field naming | `parquet_raw:number`, `parquet_raw:hash` -- correct per Goldsky convention |

**RAW column counts:**
- Blocks: 22 columns (20 source + 2 audit) -- includes `total_difficulty`, `withdrawals_root`; no `receipts_root`
- Transactions: 28 columns (26 source + 2 audit) -- includes 5 L1 fee receipt fields + `max_fee_per_blob_gas`
- Events: 12 columns (10 source + 2 audit) -- minimal Goldsky log schema
- TIP-20 Transfers: 13 columns (11 source + 2 audit) -- `sender`, `recipient`, `amount`, `contract_address`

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
| blocks | `object_construct_keep_null(...)` | `consensus` (difficulty, total_difficulty, sha3_uncles, withdrawals_root) | YES -- non-universal block header fields packed per convention |
| transactions | `object_construct_keep_null(...)` | `l1_settlement_data` (5 fields), `blobs` (1 field) | YES -- matches Goldsky L1 pattern (fields will be NULL for L1 chain) |
| events | `null::variant` | None | YES -- TIP-20 data added in Silver, not Bronze |
| tip20_transfers | `object_construct_keep_null(...)` | `decoded_event_data` (event_type, decoded_log) | YES -- builds `additional_chain_metadata` directly; Silver consumes via COALESCE |

**`consensus` fields (blocks):**
- `difficulty` -- converted via `goldsky_hex_to_number`
- `total_difficulty` -- converted via `goldsky_hex_to_number`
- `sha3_uncles` -- passthrough from RAW
- `withdrawals_root` -- passthrough from RAW

**`l1_settlement_data` fields (transactions):**
- `l1_fee` -- converted via `goldsky_hex_to_number` (NULL for L1)
- `l1_gas_used` -- converted (NULL for L1)
- `l1_gas_price` -- converted (NULL for L1)
- `l1_fee_scalar` -- converted (NULL for L1)
- `l1_blob_base_fee` -- converted (NULL for L1)

**`blobs` fields (transactions):**
- `max_fee_per_blob_gas` -- converted (NULL for L1)

**Note:** Tempo is classified as L1 in chain seed. The `l1_settlement_data` domain is packed with all-NULL fields from the Goldsky parquet. This is the same pattern as Berachain and Story -- functionally benign, the unified layer's `additional_chain_metadata:l1_settlement_data:l1_fee` correctly returns NULL.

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
No `has_override`, `override_event_type`, or `override_decoded_log` anywhere in Tempo models. Bronze TIP-20 model builds `additional_chain_metadata` directly (matching the Optimism genesis pattern). Silver consumes via `COALESCE(tip20.additional_chain_metadata, e.additional_chain_metadata)`. CLEAN.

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
- No IFF conditional, no repacking -- structure built once at Bronze, passed through at Silver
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
Correct -- chains Bronze hash, includes TIP-20 Bronze hash (avoids JSON serialization of VARIANT).

---

## Phase 5: Gold Layer Validation

### Configuration

| Model | materialized | incremental_strategy | cluster_by | warehouse | pre_hook |
|-------|-------------|---------------------|-----------|-----------|----------|
| gold_tempo_blocks | incremental | merge | block_date | NEXTGEN_TEMPO_SMALL | dynamic_warehouse_prehook(SMALL, XL) |
| gold_tempo_transactions | incremental | merge | block_date | NEXTGEN_TEMPO_SMALL | dynamic_warehouse_prehook(SMALL, XL) |
| gold_tempo_events | incremental | merge | block_date | NEXTGEN_TEMPO_SMALL | dynamic_warehouse_prehook(SMALL, XL) |

All 3 Gold models use `{{ gold_columns('evm', '<fact_type>') }}` macro for column selection -- no hardcoded column lists.

### Gold Transactions -- 24-Column Slim Schema

Verified via `gold_columns('evm', 'transactions')` macro (source: `macros/config/gold_schema.sql`):
```
block_number, block_timestamp, block_date, transaction_hash,
from_address, to_address, origin_function_signature, value,
tx_fee, tx_succeeded, gas_used, effective_gas_price,
transaction_index, chain, artemis_chain_id,
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas, value_precise_raw,
additional_chain_metadata,
input_data,
ingested_at, source_row_hash
```

`additional_chain_metadata` is a VARIANT passthrough at Gold. The `l1_fee` extraction (`additional_chain_metadata:l1_settlement_data:l1_fee::float`) happens downstream in the unified EVM layer -- not in the per-chain Gold model. For Tempo (L1), this correctly returns NULL.

### Gold Blocks -- 26-Column Slim Schema

Verified via `gold_columns('evm', 'blocks')` macro:
```
block_number, block_hash, block_timestamp, block_date,
transaction_count, size, miner, extra_data, parent_hash,
logs_bloom, nonce, gas_used, gas_limit, base_fee_per_gas,
receipts_root, state_root, transactions_root,
block_burn, additional_chain_metadata,
artemis_chain_id, chain, vm_type, source_system,
ingested_at, updated_at, source_row_hash
```

- `receipts_root`: NULL-padded at Bronze (not available in Tempo Goldsky parquet)
- `additional_chain_metadata`: Carries `consensus` domain from Bronze (difficulty, total_difficulty, sha3_uncles, withdrawals_root)

### Gold Events -- 27-Column Schema

Verified via `gold_columns('evm', 'events')` macro. All 27 columns from Silver passthrough. `additional_chain_metadata` carries `decoded_event_data` domain for TIP-20 transfers (NULL for non-TIP-20 events).

### Gold Data Flow

| Model | Source | Reason |
|-------|--------|--------|
| gold_tempo_blocks | bronze_tempo_blocks | Silver deprecated |
| gold_tempo_transactions | bronze_tempo_transactions | Silver deprecated |
| gold_tempo_events | silver_tempo_events | TX addr enrichment + TIP-20 decoded data needed |

---

## Phase 6: Schema.yml Validation

| Layer | File | Tests | `additional_chain_metadata` Documented |
|-------|------|-------|---------------------------------------|
| RAW | YES | not_null on block_timestamp + primary keys | N/A (not in RAW) |
| Bronze | YES | equal_rowcount (4), timestamp_range_match (4), FK (4) | YES -- blocks: consensus domain; transactions: l1_settlement_data + blobs; events: NULL; tip20_transfers: decoded_event_data domain |
| Silver | YES | timestamp_range_match (events), FK (warn severity) | YES -- decoded_event_data domain documented |
| Gold | YES | equal_rowcount (3), FK (3) | YES -- blocks: consensus domain; transactions: VARIANT passthrough; events: decoded_event_data domain |

### Gold Schema.yml Column Counts

| Model | SQL Columns (via gold_columns macro) | Schema.yml Columns | Match? |
|-------|--------------------------------------|-------------------|--------|
| gold_tempo_blocks | 26 | 26 | YES |
| gold_tempo_transactions | 24 | 24 | YES |
| gold_tempo_events | 27 | 27 | YES |

---

## Phase 7: Project Config + Seeds

| Check | Status |
|-------|--------|
| dbt_project.yml | Chain config present with RAW/Bronze/Silver/Gold layer database/schema assignments |
| evm_chains_config `enabled` | `false` (unified layer not yet active) |
| evm_chains_config `fact_types` | `["blocks", "events", "transactions"]` -- 3 (no traces) |
| Chain seed | chain_id 4217, USD/18, layer-1, smart-contracts, reth |
| Protocol contracts | None in seed (new chain) |

---

## Phase 8: Cross-Chain Consistency

Reference comparison against Goldsky L1 pattern (Linea for `additional_chain_metadata` pattern):

### Bronze Layer

| Component | Finding | Status |
|-----------|---------|--------|
| Bronze TX -- `additional_chain_metadata` structure | Matches pattern: `l1_settlement_data` (5 fields) + `blobs` (1 field) | CONSISTENT |
| Bronze TX -- hash field set | 19 mutable fields hashed | CONSISTENT |
| Bronze blocks -- `additional_chain_metadata` | Packs `consensus` domain (difficulty, total_difficulty, sha3_uncles, withdrawals_root) -- matches Linea pattern | CONSISTENT |
| Bronze blocks -- core fields | Standard Goldsky parquet extraction with hex-to-number conversions | CONSISTENT |
| Bronze events -- output columns | Standard Goldsky log schema with topics parsing | CONSISTENT |

### Silver Layer

| Component | Finding | Status |
|-----------|---------|--------|
| Silver events -- TX join | LEFT JOIN on tx_hash + block_number | CONSISTENT |
| Silver events -- hash chaining | Bronze-hash-chaining pattern with enrichment fields | CONSISTENT |
| Silver events -- TIP-20 join | Tempo-only: LEFT JOIN to bronze_tip20_transfers | JUSTIFIED -- Tempo-specific enrichment |
| Silver transactions | DEPRECATED (`enabled=false`) | CONSISTENT |
| Silver blocks | DEPRECATED (`enabled=false`) | CONSISTENT |

### Gold Layer

| Component | Finding | Status |
|-----------|---------|--------|
| Gold TX -- 24-column schema | Uses `gold_columns('evm', 'transactions')` macro | CONSISTENT |
| Gold TX -- `additional_chain_metadata` | VARIANT passthrough from Bronze | CONSISTENT |
| Gold events -- 27-column schema | Uses `gold_columns('evm', 'events')` macro | CONSISTENT |
| Gold events -- `additional_chain_metadata` | Carries `decoded_event_data` for TIP-20 from Silver | JUSTIFIED -- Tempo-specific |
| Gold blocks -- 26-column schema | Uses `gold_columns('evm', 'blocks')` macro | CONSISTENT |

---

## TIP-20 Decoded Event Pattern

### Architecture

Tempo's TIP-20 is an enshrined stablecoin token standard with pre-decoded transfer data available in a separate Goldsky parquet source. The implementation uses the `additional_chain_metadata:decoded_event_data` domain.

This follows the **LEFT JOIN enrichment pattern**: TIP-20 data enriches existing events (the event already exists in bronze_events; tip20 provides supplementary decoded data). Contrast with Optimism's **UNION ALL tack-in pattern** where genesis events are entirely new synthetic rows.

Both patterns build `additional_chain_metadata` directly at Bronze -- the structure is created once at the source and passed through, never repacked at a later layer.

### Data Flow

```
RAW: raw_tempo_tip20_transfers (separate Goldsky parquet source)
  |
Bronze: bronze_tempo_tip20_transfers (builds additional_chain_metadata directly with decoded_event_data domain)
  |
Silver: silver_tempo_events (LEFT JOIN: COALESCE attaches tip20 metadata to matching events)
  |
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

### Issues Found and Fixed in This Pass (2026-03-04)

| Sev | Issue | Status |
|-----|-------|--------|
| P2 (Doc) | **Report blocks `additional_chain_metadata` mismatch.** Previous report said blocks `additional_chain_metadata` = `null::variant` but Bronze SQL actually packs `consensus` domain with 4 fields (difficulty, total_difficulty, sha3_uncles, withdrawals_root). **Fixed** -- report now correctly documents `consensus` domain. |
| P2 (Doc) | **Report Gold transactions column 21 mismatch.** Previous report listed `l1_fee` as Gold transactions column 21 but `gold_schema.sql` outputs `additional_chain_metadata` (VARIANT passthrough). The `l1_fee` extraction happens in the unified layer, not per-chain Gold. **Fixed** -- column list corrected to `additional_chain_metadata`. |
| P2 (Doc) | **Report Gold blocks column count stale.** Previous report said Gold blocks = 41 columns. Post-blocks-schema-refactor, `gold_columns('evm', 'blocks')` outputs 26 columns. **Fixed** -- column count corrected to 26. |
| P2 (Doc) | **Report Phase 8 blocks metadata comparison stale.** Said "Both `null::variant`" for blocks `additional_chain_metadata` but Tempo actually packs `consensus` domain. **Fixed** -- cross-chain comparison updated. |
| P2 (Doc) | **Report Phase 1 legacy assessment incomplete.** Said "no legacy models exist" but `models/staging/tempo_andantino/` has 11 models + `models/projects/tempo_andantino/` has 1 model. These are testnet equivalent. **Fixed** -- full legacy model inventory added with source tracing. |
| P2 (Doc) | **Report Phase 7 stale chain seed description.** Referenced "Hypercore VM" (already noted as fixed in prior findings but not updated in the Phase 7 table). **Fixed** -- corrected to `reth`. |
| P2 (Doc) | **Report Phase 6 Bronze tip20_transfers description stale.** Referenced "override_decoded_log" but this was replaced by `decoded_event_data` domain. **Fixed**. |

### Previously Fixed Issues (2026-02-18/19)

| Sev | Issue | Status |
|-----|-------|--------|
| ~~P2 (Doc)~~ | **RAW transactions comment mislabeling.** Line 58 said "Tempo is an L2" -- chain seed correctly says `layer-1`. **Fixed.** |
| ~~P2 (Doc)~~ | **Silver schema.yml comment inconsistency.** Said "inner join filtering" but SQL uses LEFT JOIN. **Fixed.** |
| ~~P2 (Doc)~~ | **Bronze tip20_transfers schema.yml drift.** Only 1 of 16 columns documented. **Fixed** -- all 16 columns now documented. |
| ~~P2 (Doc)~~ | **Old report referenced "Hypercore VM".** Web-verified: Tempo is EVM (Reth-based L1, Stripe/Paradigm). Hypercore is Hyperliquid's VM, not Tempo's. **Fixed.** |
| ~~P2 (Info)~~ | **TIP-20 decoded data pattern refined.** Old `override_decoded_log` intermediate column eliminated. Bronze now builds `additional_chain_metadata` directly (matching Optimism genesis pattern). Silver uses `COALESCE` instead of `IFF` + repacking. **Updated 2026-02-19.** |

### Open Informational Items

| Sev | Issue | Status |
|-----|-------|--------|
| P2 (Info) | **No traces.** Goldsky does not provide traces parquet for Tempo. `fact_types` correctly lists 3 types (blocks, events, transactions). |
| P2 (Info) | **No protocol contracts in seed.** New chain -- no stablecoins or tokens added yet. |
| P2 (Info) | **`l1_settlement_data` domain packing (benign).** Since Tempo is L1, all fields in `l1_settlement_data` and `blobs` domains are NULL. Same pattern as Berachain, Story. Packed per convention (key exists in upstream parquet). Functionally benign -- unified layer `l1_fee` correctly returns NULL. |
| P2 (Info) | **Legacy `tempo_andantino` models are all derivations.** No true data gaps. Bottleneck for metrics parity is decoded events layer, not core pipeline. |
