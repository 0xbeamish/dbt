# Chain Migration Validation Report: Unichain (God PR Re-validation)

## Summary
- **Migration Date:** 2026-02-10 (initial), **Re-validated:** 2026-02-18, **Updated:** 2026-03-03
- **Validator:** @chrisrogers (via Claude Code)
- **PR:** #3079 (`akhil/nextgen-god-branch`)
- **Status:** PASS (P2 documentation issues fixed, 1 P2 cosmetic remaining)
- **Provider:** Goldsky | **Chain Type:** L2 (OP Stack) | **Chain ID:** 130
- **Reference Chain:** Ink (Goldsky OP Stack)
- **Warehouses:** `NEXTGEN_UNICHAIN_MEDIUM` and `NEXTGEN_UNICHAIN_2XL` (upsized from SMALL/XL, 2026-03-04)

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 0. Orientation | PASS | Goldsky OP Stack L2, 4 fact types, Ink reference |
| 1. Legacy Completeness | PASS | 12 legacy models — all derivations, no true data gaps |
| 2. RAW Layer | PASS | No forbidden patterns; block_timestamp format varies by table (documented) |
| 3. Bronze Layer | PASS | `additional_chain_metadata` correct: `l1_settlement_data` + `blobs` domains on txns, NULL on others |
| 4. Silver Layer | PASS | Blocks/txns deprecated, events/traces active (tx addr enrichment via LEFT JOIN) |
| 5. Gold Layer | PASS | 24-column slim txns, l1_fee extracted, all 4 models correct |
| 6. Schema.yml | PASS | Fixed: override columns removed, `additional_chain_metadata` documented, RAW/Bronze phantom columns removed |
| 7. Project Config + Seeds | PASS | enabled: true, 4 fact_types, chain/protocol/contracts seeds correct |
| 8. Cross-Chain Consistency | PASS | Matches Ink reference; minor: blocks `additional_chain_metadata` omits `total_difficulty` (empty on OP Stack) |

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Legacy Model Inventory

| Legacy Model | Ultimate Source | Classification | Nextgen Placement |
|-------------|----------------|----------------|-------------------|
| `fact_unichain_transactions` | `raw_unichain_transactions_parquet` (Goldsky) | Core — migrated | RAW/Bronze/Gold transactions |
| `fact_unichain_events` | `raw_unichain_logs_parquet` (Goldsky) | Core — migrated | RAW/Bronze/Silver/Gold events |
| `fact_unichain_decoded_events` | `fact_unichain_events` + ABI decoding | **Derivation** | Decoded events layer (post-Gold) |
| `fact_unichain_token_transfers` | `fact_unichain_events` (ERC-20 Transfer filter) | **Derivation** | Decoded events layer (post-Gold) |
| `fact_unichain_fundamental_metrics` | `fact_unichain_transactions` + L1 cost + CoinGecko | **Derivation** | Analytics/metrics layer |
| `fact_unichain_daily_dex_volumes` | Dune Analytics DEX volume data | **Derivation** | Analytics/metrics layer |
| `fact_unichain_l1_bridge_transfers` | Ethereum L1 events (`0x8101...feea`) | **Derivation** | Cross-chain pipeline |
| `fact_unichain_l2_bridge_transfers` | Unichain L2 decoded events | **Derivation** | Decoded events layer (post-Gold) |
| `fact_unichain_bridge_complete_transfers` | L1 + L2 bridge transfers | **Derivation** | Cross-chain pipeline |
| `fact_unichain_bridge_transfers` | L1 decoded + complete transfers | **Derivation** | Cross-chain pipeline |
| `fact_unichain_bridge_flows` | `bridge_complete_transfers` (aggregated) | **Derivation** | Analytics/metrics layer |
| `ez_unichain_metrics` | fundamental_metrics + dex_volumes + CoinGecko | **Derivation** | Analytics/metrics layer |

**Conclusion:** No true data gaps. All 10 non-core legacy models are derivations of data already in Gold (events, transactions) or external sources (Dune, CoinGecko, Ethereum L1). No genesis data, no pre-migration tack-ins. Bottleneck for metrics parity is the decoded events layer.

---

## Phase 2: RAW Layer Validation

### Forbidden Pattern Scan

| Pattern | Status |
|---------|--------|
| `null::` (NULL-padding) | PASS — not found |
| `lower(` (address normalization) | PASS — not found |
| `::date as` / `* 1e9` / `md5(` / `concat_ws` (computed columns) | PASS — not found |

### Goldsky Phantom Column Check

- **Traces:** `reward_type` and `error` removed (documented as phantom — not in Unichain parquet, confirmed via LATERAL FLATTEN). Correct.
- **Transactions:** `receipt_root_hash`, `blob_versioned_hashes`, `receipt_l1_block_number`, `gateway_fee`, `fee_currency`, `gateway_fee_recipient` — NOT extracted in SQL (correct), but some documented in RAW schema.yml as phantom columns (see Phase 6).

### block_timestamp Format Variance

| RAW Model | Format | Method |
|-----------|--------|--------|
| blocks | Unix epoch integer | `to_timestamp(parquet_raw:block_timestamp::number)` |
| events | timestamp_ntz | `parquet_raw:block_timestamp::timestamp_ntz` |
| traces | Unix epoch integer | `to_timestamp(parquet_raw:block_timestamp::number)` |
| transactions | timestamp_ntz | `parquet_raw:block_timestamp::timestamp_ntz` |

Ink uses `::timestamp_ntz` for all 4. Unichain uses `to_timestamp()` for blocks/traces. This suggests Goldsky provides different formats per table for Unichain. Functionally correct if pipeline was verified during initial migration.

---

## Phase 3: Bronze Layer Validation

### Standard Transformations

| Transformation | Status |
|----------------|--------|
| `LOWER()` on address columns | PASS — all address columns lowercased |
| `block_date` computation | PASS — `block_timestamp::date as block_date` |
| Chain metadata cross join | PASS — `gold_chains_metadata` where chain='unichain' |
| `source_row_hash` (md5) | PASS — md5(concat_ws) on mutable fields |
| `source_unique_id` | PASS — Goldsky `id` field |

### `additional_chain_metadata` Assessment

| Bronze Model | Expression | Domains |
|-------------|------------|---------|
| **blocks** | `object_construct_keep_null(...)` | `consensus` (3 fields: difficulty, sha3_uncles, withdrawals_root) |
| **events** | `null::variant` | None (correct — no chain-specific event data at Bronze) |
| **traces** | `null::variant` | None (correct — no chain-specific trace data) |
| **transactions** | `object_construct_keep_null(...)` | `l1_settlement_data` + `blobs` |

**`l1_settlement_data` domain contents (7 fields):**
- `l1_fee` (total L1 data posting fee)
- `l1_gas_used` (estimated L1 gas)
- `l1_gas_price` (L1 base fee)
- `l1_fee_scalar` (pre-Ecotone multiplier)
- `l1_blob_base_fee` (post-Ecotone blob price)
- `l1_blob_base_fee_scalar` (post-Ecotone scalar, already number from RAW)
- `l1_base_fee_scalar` (post-Ecotone scalar, already number from RAW)

**`blobs` domain contents (1 field):**
- `max_fee_per_blob_gas` (EIP-4844)

**`additional_chain_metadata` NOT in hash:** PASS — hash uses individual source fields (`l1_fee_converted`, `l1_gas_used_converted`, etc.)

**Matches Ink reference:** PASS — identical domain structure and field set.

### Stale Override Columns

SQL models: **PASS** — no `has_override`/`override_event_type`/`override_decoded_log` in any SQL file.
Schema.yml: **FAIL** — 9 stale references remain (see Phase 6).

### Unique Keys

| Model | Unique Key | Expected | Status |
|-------|-----------|----------|--------|
| blocks | `"block_number"` | `"block_number"` | PASS |
| transactions | `"transaction_hash"` | `"transaction_hash"` | PASS |
| events | `["transaction_hash", "event_index"]` | `["transaction_hash", "event_index"]` | PASS |
| traces | `["transaction_hash", "trace_index"]` | `["transaction_hash", "trace_index"]` | PASS |

---

## Phase 4: Silver Layer Validation

| Model | Status | Justification |
|-------|--------|---------------|
| blocks | `enabled=false` | Correct — no enrichment needed |
| transactions | `enabled=false` | Correct — no enrichment needed |
| events | **Active** | Goldsky doesn't provide tx_from/tx_to in logs — LEFT JOIN to bronze_transactions |
| traces | **Active** | Goldsky doesn't provide tx_from/tx_to in traces — LEFT JOIN to bronze_transactions |

### `additional_chain_metadata` Passthrough

- Events: `e.additional_chain_metadata` — PASS (passthrough from Bronze)
- Traces: `t.additional_chain_metadata` — PASS (passthrough from Bronze)

### Hash Chaining

Both active Silver models chain from Bronze hash:
```sql
md5(concat_ws('|',
    e.source_row_hash,  -- Bronze hash chained
    coalesce(lower(t.to_address), ''),
    coalesce(lower(t.from_address), ''),
    coalesce(t.origin_function_signature, ''),
    coalesce(t.tx_succeeded::varchar, '')
))
```
PASS.

---

## Phase 5: Gold Layer Validation

### Configuration Check

| Config | blocks | events | traces | transactions |
|--------|--------|--------|--------|-------------|
| `materialized="incremental"` | PASS | PASS | PASS | PASS |
| `incremental_strategy="merge"` | PASS | PASS | PASS | PASS |
| `cluster_by=["block_date"]` | PASS | PASS | PASS | PASS |
| `snowflake_warehouse='NEXTGEN_UNICHAIN_MEDIUM'` | PASS | PASS | PASS | PASS |
| `pre_hook=[dynamic_warehouse_prehook(...)]` | PASS | PASS | PASS | PASS |

### Gold Transactions — 24-Column Schema

```
block_number, block_timestamp, block_date, transaction_hash,      -- 4
from_address, to_address, origin_function_signature, value,        -- 4
tx_fee, tx_succeeded, gas_used, effective_gas_price,               -- 4
transaction_index, chain, artemis_chain_id,                        -- 3
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas,     -- 4
value_precise_raw,                                                 -- 1
l1_fee,                                                            -- 1 (unpacked from additional_chain_metadata)
input_data,                                                        -- 1
ingested_at, source_row_hash                                       -- 2
```
**24 columns — PASS.** Matches Ink reference exactly.

### l1_fee Extraction
```sql
additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee
```
PASS — correct VARIANT path extraction.

### Data Flow

| Gold Model | Reads From | Correct? |
|-----------|-----------|----------|
| blocks | Bronze (direct) | PASS |
| transactions | Bronze (direct) | PASS |
| events | Silver (enriched) | PASS |
| traces | Silver (enriched) | PASS |

### Stale Columns in Gold SQL

No `has_override`, `override_event_type`, `override_decoded_log`, `builder_entity`/`builder_category` (as separate tx columns) in Gold SQL. PASS.

---

## Phase 6: Schema.yml Validation

### File Existence

All 4 layers have schema.yml: PASS.

### Stale Override Column References — FIXED (2026-03-03)

9 stale `has_override`/`override_event_type`/`override_decoded_log` references removed from Bronze, Silver, and Gold events schema.yml. Replaced with `additional_chain_metadata` documentation.

### `additional_chain_metadata` Documentation — FIXED (2026-03-03)

`additional_chain_metadata` now documented in all schema.yml files:
- Bronze: blocks (consensus domain), events (NULL), traces (NULL), transactions (l1_settlement_data + blobs domains)
- Silver: events (passthrough), traces (passthrough)
- Gold: blocks (consensus domain), events (NULL), traces (NULL), transactions (was already documented)

### RAW Transactions Schema.yml Phantom Columns — FIXED (2026-03-03)

Removed 6 phantom columns: `receipt_root_hash`, `blob_versioned_hashes`, `receipt_l1_block_number`, `gateway_fee`, `fee_currency`, `gateway_fee_recipient`.

### Bronze Transactions Schema.yml Phantom Columns — FIXED (2026-03-03)

Removed 15 phantom columns that were documented but not output by the SQL:
- `blob_versioned_hashes`, `blob_gas_used`, `blob_gas_price`, `y_parity`
- `access_list`, `authorization_list`, `r`, `s`, `v`
- `fallback_price`, `l1_fee` (as separate column), `l1_transaction_metadata`
- `has_override`, `override_event_type`, `override_decoded_log`

Added `receipt_contract_address`, `source_unique_id`, `additional_chain_metadata` (output by SQL but previously undocumented).

### Remaining P2: `total_difficulty` Omitted from Bronze Blocks

RAW extracts `total_difficulty` from parquet, but Bronze `converted_blocks` CTE does not pass it through to `additional_chain_metadata:consensus`. Ink includes it. On OP Stack, `total_difficulty` is always empty/0, so no runtime impact. Cosmetic inconsistency only.

---

## Phase 7: Project Config + Seeds

| Check | Status | Detail |
|-------|--------|--------|
| `dbt_project.yml` enabled | PASS | `enabled: true` |
| `dbt_project.yml` fact_types | PASS | `["blocks", "events", "transactions", "traces"]` |
| `chains_seed.csv` | PASS | L2, OP Stack, chain_id 130, ETH, settlement_chain_id 1, ethereum DA |
| `protocol_contracts_seed.csv` | PASS | 3 contracts: L1 bridge, batch submitter, dispute game factory |
| `protocols_seed.csv` | PASS | `unichain` protocol entry present |

---

## Phase 8: Cross-Chain Consistency (vs Ink Reference)

### RAW Layer

| Field | Unichain | Ink | Match? |
|-------|----------|-----|--------|
| Transaction columns | 30 | 30 | PASS — identical set |
| Event columns | 12 | 12 | PASS — identical set |
| Block columns | 22 | 22 | PASS — identical set |
| Trace columns (Unichain) | 21 (has `trace_id`, no `error`) | 20 (has `error`, no `trace_id`) | Explainable — phantom column differences |

### Bronze Transactions — `additional_chain_metadata`

Both pack identical `l1_settlement_data` (7 fields) + `blobs` (1 field) domains. PASS.

### Silver Layer

Both chains have identical pattern: events + traces active via LEFT JOIN to bronze_transactions, blocks + transactions deprecated. PASS.

### Gold Transactions

Both produce identical 24-column slim schema with `l1_fee` unpacked via `additional_chain_metadata:l1_settlement_data:l1_fee::float`. PASS.

---

## Issues Summary

| Sev | Issue | Location | Status |
|-----|-------|----------|--------|
| ~~P2~~ | ~~9 stale override column references in schema.yml~~ | ~~Bronze/Silver/Gold events schema.yml~~ | **Fixed** (2026-03-03) |
| ~~P2~~ | ~~`additional_chain_metadata` not documented in any schema.yml~~ | ~~All layers~~ | **Fixed** (2026-03-03) |
| ~~P2~~ | ~~RAW/Bronze transactions schema.yml phantom columns (~20 total)~~ | ~~`raw/schema.yml`, `bronze/schema.yml`~~ | **Fixed** (2026-03-03) |
| P2 | `total_difficulty` omitted from Bronze blocks `additional_chain_metadata` (Ink has it) | `bronze_unichain_blocks.sql` | Open (cosmetic, no data impact on OP Stack) |

No P0 or P1 issues. Warehouses created (2026-03-03). Dagster job/schedule still needed for production deployment.

---

## Previously Fixed Issues (from initial validation)

1. **Bridge contract description** — corrected L1StandardBridge vs OptimismPortal
2. **DisputeGameFactory misclassification** — corrected contract subtype
3. **protocols_seed.csv formatting** — removed extra comma in `sbc` row

---

## Metrics Parity Dependency Chain

```
Gold transactions/events/traces (DONE)
    |
    v
Decoded events layer (BOTTLENECK — not yet built)
    |
    +---> Token transfers
    +---> Bridge events (L2 side)
    +---> DEX swaps
    |
    v
Analytics / Metrics layer
    |
    +---> fact_unichain_fundamental_metrics (needs: transactions + L1 cost + price)
    +---> fact_unichain_daily_dex_volumes (needs: Dune DEX data)
    +---> Bridge flows (needs: L1 + L2 bridge events)
    +---> ez_unichain_metrics (needs: all of the above)
```
