# Monad NextGen Migration Validation Report

**Chain:** Monad (chain_id: 143)
**Provider:** Dune (`zksync_dune.monad`)
**Chain Type:** Layer 1 (EVM-compatible, parallel execution)
**PR:** #3079 (`akhil/nextgen-god-branch`)
**Validated:** 2026-02-18
**Reference Chain:** Kaia (Dune L1)

---

## Phase Results Summary

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Dune provider, L1, 4 fact types (blocks, events, traces, transactions) |
| 1 | Legacy Completeness | PASS | 19 legacy models — all derivations, no true data gaps |
| 2 | RAW Layer | PASS | No forbidden patterns |
| 3 | Bronze Layer | PASS | `additional_chain_metadata` has 2 domains (`chain_specific_fees`, `eip7702_delegation_data`) |
| 4 | Silver Layer | PASS | Correctly omitted (Dune provides tx addresses in logs/traces) |
| 5 | Gold Layer | PASS | 24-column schema, `l1_fee` extraction returns NULL (correct for L1) |
| 6 | Schema.yml | PASS | Present for all layers, documented |
| 7 | Config + Seeds | PASS | `monad` protocol added, 6 stablecoin contracts in seed, blocks in fact_types |
| 8 | Cross-Chain Consistency | PASS | Matches Kaia reference (Dune L1) |

**Overall Status: PASS**

---

## Phase 0: Orientation

### Chain Context

| Property | Value |
|----------|-------|
| Provider | Dune (`zksync_dune.monad`) |
| Chain Type | Layer 1 (chain seed: `layer-1`) |
| Chain ID | 143 (`eip155:143`) |
| Native Token | MON (18 decimals) |
| Silver Status | No Silver layer (Dune provides tx addresses in logs/traces) |
| Fact Types | blocks, events, traces, transactions |
| Special Patterns | EIP-7702 authorization list, hex value conversion (VALUE_BINARY), EIP-4844 blob fields in blocks |

### Reference Chain

**Kaia** (Dune L1) — same provider, same chain type. Kaia has `chain_specific_fees` domain with `fee_payer` (Klaytn delegation) and `priority_fee_per_gas`.

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Legacy Model Inventory

| Location | Count |
|----------|-------|
| `models/staging/monad/` | 17 models |
| `models/projects/monad/core/` | 2 models |
| **Total** | **19 models** |

### Classification Summary

**No true data gaps found.** All 19 legacy models are derivations of data already captured in nextgen Gold (blocks, events, traces, transactions).

| Nextgen Placement | Count | Legacy Models |
|-------------------|-------|---------------|
| **Core pipeline** (already in nextgen) | 2 | `fact_monad_events` (→ Gold events), `fact_monad_transactions_v2` (→ Gold transactions) |
| **Decoded events layer** (post-Gold) | 3 | `fact_monad_decoded_events`, `fact_monad_token_transfers`, `fact_monad_stablecoin_transfers` |
| **Trace-derived layer** (post-Gold) | 1 | `dim_monad_contract_addresses` (CREATE traces) |
| **Stablecoin analytics** (post-decoded) | 6 | `fact_monad_stablecoin_balances`, `fact_monad_stablecoin_contracts`, `fact_monad_stablecoin_metrics_all`, `fact_monad_stablecoin_metrics_artemis`, `fact_monad_stablecoin_metrics_p2p`, `fact_monad_p2p_stablecoin_transfers` |
| **Address analytics** (post-decoded) | 3 | `fact_monad_address_balances`, `fact_monad_address_credits`, `fact_monad_address_debits` |
| **Metrics layer** | 3 | `fact_monad_revenue`, `fact_monad_rolling_active_addresses`, `ez_monad_metrics` |
| **Seed CSV** | 1 | `fact_monad_stablecoin_contracts` (hardcoded VALUES → migrated to protocol_contracts_seed) |
| **Stablecoin metrics** | — | `ez_monad_stablecoin_metrics_by_address_with_labels` (multi-source aggregation) |

### Source Tracing Detail

| Legacy Model | Ultimate Source | In Gold? | Evidence |
|-------------|---------------|----------|----------|
| `fact_monad_events` | `zksync_dune.monad.logs` via `clean_dune_evm_events` macro | YES (Gold events) | Same Dune source as nextgen |
| `fact_monad_transactions_v2` | `source("MONAD_DUNE", "transactions")` | YES (Gold transactions) | Same Dune source |
| `fact_monad_decoded_events` | `ref("fact_monad_events")` + `dim_events_silver` | Derivation | Decoded from event logs |
| `fact_monad_token_transfers` | `ref("fact_monad_decoded_events")` + pricing | Derivation | ERC20 Transfer decode |
| `fact_monad_stablecoin_transfers` | `ref("fact_monad_token_transfers")` + stablecoin contracts | Derivation | Filtered transfers |
| `fact_monad_revenue` | `ref("fact_monad_transactions_v2")` + `source("MONAD_DUNE", "blocks")` | Derivation | Fee aggregation |
| `dim_monad_contract_addresses` | `zksync_dune.monad.traces` (CREATE ops) | YES (Gold traces) | Trace-derived |
| All stablecoin/address/metrics models | Downstream of above | Derivation | Multi-level aggregations |

### Dependency Chain for Metrics Parity

```
Gold events ──► decoded events ──► token transfers ──► stablecoin transfers ──► metrics
Gold traces ──► contract addresses ──► P2P filtering ──► stablecoin metrics
Gold transactions ──► revenue ──► ez_metrics
                   ──► rolling active addresses ──► ez_metrics
```

**Bottleneck:** Decoded events layer (not the core pipeline).

---

## Phase 2: RAW Layer Validation

### Forbidden Pattern Scan

| Check | Result | Evidence |
|-------|--------|----------|
| NULL-padding (`null::`) | PASS | No matches in RAW SQL files |
| LOWER() | PASS | Only in comments (rules documentation) |
| Computed columns (`::date as`, `md5(`, `concat_ws`) | PASS | Only `block_date::date as block_date` (type cast of Dune-provided BLOCK_DATE, not a computation) |

### RAW Column Inventory

| Model | Columns | Source Table |
|-------|---------|-------------|
| `raw_monad_blocks` | 29 (TIME through PARENT_BEACON_BLOCK_ROOT_HEX + audit) | `monad.blocks` |
| `raw_monad_events` | 23 (BLOCK_TIME through TX_TO_HEX + audit) | `monad.logs` |
| `raw_monad_traces` | 30 (BLOCK_TIME through BLOCK_DATE + audit) | `monad.traces` |
| `raw_monad_transactions` | 28 (block_time through authorization_list + audit) | `monad.transactions` |

### Notable RAW Patterns

- **Blocks with EIP-4844 fields**: `BLOB_GAS_USED`, `EXCESS_BLOB_GAS`, `PARENT_BEACON_BLOCK_ROOT` + hex variant — Monad Dune source has these (Kaia does not)
- **Trace VALUE overflow guard** (line 33-37): `CASE WHEN VALUE > 1e38 THEN NULL ELSE VALUE::number(38,0) END` — matches Sei pattern for uint256 overflow protection
- **TRACE_ADDRESS typed array** (line 62): `TRACE_ADDRESS::VARIANT::varchar` — matches Sei pattern for Dune's typed array format
- **SUB_TRACES precision** (line 51): `number(19,0)` matches upstream Dune precision
- **L1 settlement fields in RAW transactions** (lines 62-69): `l1_gas_used`, `l1_gas_price`, `l1_fee`, `l1_fee_scalar`, `l1_block_number`, `l1_timestamp`, `l1_tx_origin`, `l1_tx_origin_hex` — present in Dune common schema but **ALL NULL** (Snowflake-verified). Kept for source completeness.

---

## Phase 3: Bronze Layer Validation

### Standard Transformation Checklist

| Transformation | Blocks | Events | Traces | Transactions |
|----------------|--------|--------|--------|-------------|
| LOWER() on addresses | YES | YES | YES | YES |
| block_date computation | Dune-provided | Dune-provided | Dune-provided | Dune-provided |
| Chain metadata cross join | YES (`gold_chains_metadata`) | YES | YES | YES |
| source_row_hash (md5) | YES | YES | YES | YES |
| source_unique_id | YES (block hash) | YES (md5 of composite key) | YES (md5 of composite key) | YES (hash_hex) |
| CONVERT_TIMEZONE | YES (LA→UTC) | YES (LA→UTC) | YES (LA→UTC) | YES (LA→UTC) |

### `additional_chain_metadata` Assessment

| Model | Expression | Domains |
|-------|-----------|---------|
| **Blocks** | `null::variant` | None (correct for L1) |
| **Transactions** | `object_construct_keep_null(...)` | `chain_specific_fees`, `eip7702_delegation_data` |
| **Events** | `null::variant` | None (correct) |
| **Traces** | `null::variant` | None (correct) |

#### Transactions Domain Detail

| Domain | Fields | Status |
|--------|--------|--------|
| `chain_specific_fees` | `priority_fee_per_gas` | Valid — Dune provides |
| `eip7702_delegation_data` | `authorization_list` | Valid — EIP-7702 support |

No `l1_settlement_data` domain — correct for L1 chain. Dune L1 fee columns are always NULL and excluded from the VARIANT.

**`additional_chain_metadata` NOT in source_row_hash:** PASS — hash uses underlying source fields directly.

### ~~P1: L2 Mislabeling~~ **Fixed**

Previously, Bronze transactions model and schema.yml incorrectly described Monad as an L2. All references corrected:
- Bronze SQL comments → "Monad is an L1 chain"
- RAW transactions comment → "Dune common schema, always NULL for Monad (L1 chain)"
- Bronze schema.yml → "Monad is an L1 chain sourced from Dune"
- Gold schema.yml l1_fee → "Always NULL for Monad (L1 chain)"
- RAW schema.yml L1 field descriptions → "Dune common schema L1 field — always NULL for Monad (L1 chain)"

### Stale Override Columns

| Check | Result |
|-------|--------|
| `has_override` | Not found |
| `override_event_type` | Not found |
| `override_decoded_log` | Not found |

PASS — clean.

### Unique Key Validation

| Model | Expected | Actual | Status |
|-------|----------|--------|--------|
| Blocks | `"block_number"` (string) | `"block_number"` | PASS |
| Transactions | `"transaction_hash"` (string) | `"transaction_hash"` | PASS |
| Events | `["transaction_hash", "event_index"]` (array) | `["transaction_hash", "event_index"]` | PASS |
| Traces | `["transaction_hash", "trace_index"]` (array) | `["transaction_hash", "trace_index"]` | PASS |

---

## Phase 4: Silver Layer Validation

**Status: No Silver layer (correctly omitted)**

Dune provides `TX_FROM_HEX`/`TX_TO_HEX` directly in logs and traces tables, eliminating the need for Silver-layer transaction address enrichment joins. Events and traces get tx addresses in Bronze directly.

This matches the Dune pattern (Kaia also has no Silver).

---

## Phase 5: Gold Layer Validation

### Configuration Check

| Config | Blocks | Events | Traces | Transactions |
|--------|--------|--------|--------|-------------|
| `materialized="incremental"` | YES | YES | YES | YES |
| `incremental_strategy="merge"` | YES | YES | YES | YES |
| `cluster_by=["block_date"]` | YES | YES | YES | YES |
| `snowflake_warehouse='NEXTGEN_MONAD_SMALL'` | YES | YES | YES | YES |
| `pre_hook=[dynamic_warehouse_prehook(...)]` | YES | YES | YES | YES |
| `database="GOLD"` | YES | YES | YES | YES |

### Gold Transactions — 24-Column Schema Check

```
block_number, block_timestamp, block_date, transaction_hash,     ✅
from_address, to_address, origin_function_signature, value,       ✅
tx_fee, tx_succeeded, gas_used, effective_gas_price,              ✅
transaction_index, chain, artemis_chain_id,                       ✅
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas,    ✅
value_precise_raw,                                                 ✅
l1_fee,                                                            ✅ (additional_chain_metadata:l1_settlement_data:l1_fee::float → NULL)
input_data,                                                        ✅
ingested_at, source_row_hash                                       ✅
```

**24 columns confirmed.** Matches slim Gold schema exactly.

### Gold l1_fee Extraction

```sql
additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee
```

Present and correct. Returns NULL for Monad (L1 chain — no `l1_settlement_data` domain in the VARIANT) — expected behavior.

### Gold Blocks — Schema Match

Follows Kaia Gold blocks schema exactly (41 columns). Key differences from Kaia:
- `blob_gas_used`, `excess_blob_gas`, `parent_beacon_block_root` — **real data** from Dune (Kaia NULL-pads these)
- `transaction_count`, `mix_hash`, `extra_data`, `sha3_uncles`, `uncle_blocks`, `logs_bloom`, `withdrawals`, `withdrawals_root`, `requests_hash` — NULL-padded (not in Dune)
- Builder enrichment: static defaults (`Unknown`, `Non-Censoring`, `Block Proposer`)

### Gold Events/Traces — additional_chain_metadata Passthrough

- Events: `additional_chain_metadata` passed through from Bronze (NULL) — PASS
- Traces: `additional_chain_metadata` passed through from Bronze (NULL) — PASS

### Stale Columns Check

No `has_override`, `override_event_type`, `override_decoded_log`, or `builder_entity`/`builder_category` in Gold transactions. PASS.

---

## Phase 6: Schema.yml Validation

### File Existence

| Layer | File | Status |
|-------|------|--------|
| RAW | `monad_sources.yml` + `schema.yml` | PRESENT (blocks, events, traces, transactions) |
| Bronze | `schema.yml` | PRESENT (blocks, events, traces, transactions) |
| Gold | `schema.yml` | PRESENT (blocks, events, traces, transactions) |
| Silver | N/A (no Silver) | N/A |

### `additional_chain_metadata` Documentation

| Layer | Model | Documented? | Description |
|-------|-------|-------------|-------------|
| Bronze | blocks | YES | "NULL for Monad L1 (no chain-specific block fields)" |
| Bronze | transactions | YES | Lists 2 domains: `chain_specific_fees`, `eip7702_delegation_data`. Notes no `l1_settlement_data` for L1. |
| Bronze | events | YES | "NULL for Monad (no chain-specific event fields)" |
| Bronze | traces | YES | "NULL for Monad traces (no chain-specific trace data)" |
| Gold | blocks | YES | "NULL for Monad — no chain-specific block fields" |
| Gold | transactions | YES | "Always NULL for Monad (L1 chain — no l1_settlement_data domain)" |
| Gold | events | YES | "NULL for Monad — no chain-specific event fields exist" |
| Gold | traces | YES | "NULL for Monad traces (no chain-specific trace data)" |

### Test Definitions

| Test | Blocks | Events | Traces | Transactions |
|------|--------|--------|--------|-------------|
| `equal_rowcount` (RAW→Bronze) | YES | YES | YES | YES |
| `timestamp_range_match` (RAW→Bronze) | YES | YES | YES | YES |
| `equal_rowcount` (Bronze→Gold) | YES | YES | YES | YES |
| `unique` (PK) | — | — | — | YES (tx_hash) |
| `not_null` (PK) | — | — | YES (tx_hash) | YES (tx_hash) |

**Note:** Composite key testing is sparse — consistent with other chains.

---

## Phase 7: Project Config + Seeds

### dbt_project.yml

```yaml
- name: "monad"
  model_ref: "gold_monad"
  enabled: true
  fact_types: ["blocks", "events", "traces", "transactions"]
```

**`enabled: true`** — PASS
**`fact_types`** — All 4 types listed — PASS

### Chain Seed

```
monad,evm,eip155,143,eip155:143,MON,18,layer-1,smart-contracts,monad,,MON,18,monad,,,,Monad,https://monadvision.com,TRUE,TRUE,FALSE,FALSE,TRUE,akhilvajjhala
```

PASS — L1, no settlement_chain_id, no tech_stack (correct for L1).

### Protocol Contracts Seed

6 stablecoin contracts registered:

| Protocol | Symbol | Address | Decimals |
|----------|--------|---------|----------|
| agora | AUSD | `0x0000...012a` | 6 |
| monad | AZND | `0x4917...1fE8` | 18 |
| circle | USDC | `0x7547...b603` | 6 |
| monad | USDT0 | `0xe7cd...C82D` | 6 |
| monad | LVUSD | `0xfd44...00d1` | 18 |
| monad | suUSD | `0x8bf5...a5a8` | 18 |

### ~~P1: Missing `monad` Protocol~~ **Fixed**

`monad` protocol added to `protocols_seed.csv` (L1 blockchain, coingecko_id: monad).

### ~~P2: Legacy Stablecoin Contracts Gap~~ **Fixed**

LVUSD and suUSD added to `protocol_contracts_seed.csv`.

---

## Phase 8: Cross-Chain Consistency

### Bronze Transactions: Monad vs Kaia (Dune Reference)

| Aspect | Kaia | Monad | Consistent? |
|--------|------|-------|-------------|
| Core columns (24) | YES | YES | PASS |
| `additional_chain_metadata` | 1 domain (`chain_specific_fees`) | 2 domains | Explained (EIP-7702) |
| `priority_fee_per_gas` | In `chain_specific_fees` | In `chain_specific_fees` | PASS |
| `fee_payer` | In `chain_specific_fees` (Klaytn-specific) | N/A | Expected difference |
| `eip7702_delegation_data` | N/A | Present (`authorization_list`) | Legitimate extension |
| Gas price handling | `rt.gas_price` | `rt.gas_price::float` (explicit cast) | Minor style diff |
| Hash normalization | Standard | Same + `normalize_numeric_for_hash` macro | More defensive |

### Bronze Blocks: Monad vs Kaia (Dune Reference)

| Aspect | Kaia | Monad | Note |
|--------|------|-------|------|
| Core columns | 20 | 23 | Monad has blob_gas_used, excess_blob_gas, parent_beacon_block_root |
| Nonce conversion | Hex→number | Hex→number | Same pattern |
| block_burn | YES | YES | Same |
| additional_chain_metadata | NULL | NULL | Same |
| Row hash | 5 fields | 7 fields | Monad adds blob_gas_used, excess_blob_gas |

### Gold Transactions: Monad vs Kaia

**Identical 24-column schema.** Both extract `l1_fee` from `additional_chain_metadata:l1_settlement_data:l1_fee::float` — returns NULL for both (both are L1 chains).

### Gold Blocks: Monad vs Kaia

Same column layout. Key difference: Monad provides real blob data where Kaia NULL-pads.

---

## Resolved Findings

All issues from initial validation have been resolved:

| # | Issue | Resolution |
|---|-------|------------|
| ~~P1-1~~ | Missing `monad` protocol in protocols_seed.csv | **Fixed.** Added `monad` entry. |
| ~~P1-2~~ | L2 mislabeling in comments and schema.yml | **Fixed.** All references corrected to L1. |
| ~~P1-3~~ | Missing blocks model (56M rows in Dune) | **Fixed.** RAW→Bronze→Gold blocks created, `fact_types` updated. |
| ~~P2-1~~ | 2 missing stablecoin contracts (LVUSD, suUSD) | **Fixed.** Added to protocol_contracts_seed. |
| ~~P2-2~~ | Unnecessary `l1_settlement_data` domain packing | **Fixed.** Removed domain, kept `chain_specific_fees` + `eip7702_delegation_data`. |

## Remaining P2 Items (Informational)

| # | Issue | Note |
|---|-------|------|
| P2 (Info) | **`LOGS_DECODED` table available.** Dune provides `zksync_dune.monad.logs_decoded` — pre-decoded events that could accelerate the decoded events layer. Not currently used. | Consider adding to source definition for future decoded events pipeline. |
| P2 (Info) | **No true data gaps.** All 19 legacy models traced — all derivations. Bottleneck for metrics parity is decoded events layer, not core pipeline. |
