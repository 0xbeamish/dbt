# Avalanche NextGen Migration Validation Report (God PR Re-validation)

**PR:** #3079 (`akhil/nextgen-god-branch`)
**Date:** 2026-02-18
**Validator:** Claude Code (automated)
**Reference chain:** Ethereum (Flipside L1)
**Previous report:** 2026-01-29 (pre-refactor) — superseded by this report

---

## Chain Context

| Attribute | Value |
|-----------|-------|
| Provider | Flipside |
| Chain type | L1 (layer-1, smart-contracts) |
| Chain ID | 43114 (eip155:43114) |
| Native token | AVAX (18 decimals) |
| Silver status | All 4 deprecated (enabled=false) |
| Special patterns | C-Chain block fields packed into `additional_chain_metadata:c_chain_data` |

---

## Phase Results Summary

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 1 | Legacy completeness | **PASS** | ~44 legacy models traced; no true data gaps in core pipeline |
| 2 | RAW layer | **PASS** | Clean — no forbidden patterns |
| 3 | Bronze layer | **PASS** | All transforms correct; `additional_chain_metadata` properly implemented |
| 4 | Silver layer | **PASS** | All 4 deprecated; correct for Flipside L1 with no genesis |
| 5 | Gold layer | **PASS** | 24-col transactions, l1_fee extraction, cluster_by, warehouse config |
| 6 | Schema.yml | **PASS (P2 docs)** | All layers have schema.yml; minor RAW blocks schema.yml drift |
| 7 | Project config + seeds | **PASS** | enabled=true, all 4 fact types, protocol contracts validated |
| 8 | Cross-chain consistency | **PASS** | Matches Ethereum reference with justified differences |

**Overall: PASS**

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Inventory

- **Staging:** ~30 models in `models/staging/avalanche/`
- **Projects:** 14 models in `models/projects/avalanche/`
- **Nextgen:** 4 core fact types (blocks, transactions, events, traces) — all present

### Source Tracing Results

Every legacy model was traced to its ultimate source. **No true data gaps exist in the core pipeline.**

#### Decoded Events Layer (post-Gold)

| Legacy Model | Ultimate Source | Classification |
|-------------|----------------|----------------|
| `fact_avalanche_events` | `AVALANCHE_FLIPSIDE.fact_event_logs` | **Derivation** — data in Gold events |
| `fact_avalanche_decoded_events` | Above, via `decode_artemis_events()` | **Derivation** — decoded events layer |
| `fact_avalanche_token_transfers` | Above, via `token_transfer_events()` (topic_0 = Transfer) | **Derivation** — decoded events layer |
| `fact_avalanche_stablecoin_transfers` | `ez_decoded_event_logs` via `agg_chain_stablecoin_transfers()` | **Derivation** — decoded events layer |
| `fact_avalanche_p2p_token_transfers[_silver]` | `fact_avalanche_token_transfers` | **Derivation** — transfer analytics |
| `fact_avalanche_bridge_transfers` | Hardcoded bridge addresses + `fact_transactions` + `ez_decoded_event_logs` | **Derivation** — protocol analytics |

#### Trace-Derived Layer (post-Gold)

| Legacy Model | Ultimate Source | Classification |
|-------------|----------------|----------------|
| `fact_avalanche_p2p_native_transfers` | `AVALANCHE_FLIPSIDE.ez_native_transfers` (= filtered `fact_traces`) | **Derivation** — data in Gold traces |

#### Analytics/Metrics Layer

| Legacy Model | Ultimate Source | Classification |
|-------------|----------------|----------------|
| `fact_avalanche_transactions_v2` | `fact_transactions` + labels + prices | **Derivation** — enriched transactions |
| `fact_avalanche_contracts` | `fact_transactions` (where `to_address is null`) | **Derivation** — contract tracking |
| `fact_avalanche_rolling_active_addresses` | `fact_avalanche_transactions_v2` | **Derivation** — metric aggregation |
| `fact_avalanche_stablecoin_balances` | `ez_decoded_event_logs` | **Derivation** — balance analytics |
| `fact_avalanche_stablecoin_metrics_*` (3 variants) | Flipside events via stablecoin macros | **Derivation** — metric aggregation |
| `ez_avalanche_metrics*` (6 variants) | Refs to 15+ staging models | **Derivation** — dashboard aggregation |
| `ez_avalanche_retention` | `fact_avalanche_transactions_v2` | **Derivation** — cohort analysis |
| `fact_avalanche_bridge_flows` | `fact_avalanche_bridge_transfers` + prices | **Derivation** — bridge analytics |

#### External Data Sources (not in core Flipside event/trace/tx feed)

| Legacy Model | Source System | Classification |
|-------------|--------------|----------------|
| `fact_avalanche_c_daily_dex_volumes` | `DUNE_DEX_VOLUMES.trades` | **External** — Dune integration layer |
| `fact_avalanche_nft_trading_volume` | `AVALANCHE_FLIPSIDE_NFT.ez_nft_sales` | **External** — NFT analytics layer |
| `fact_avalanche_amount_staked_silver` | `PROD_LANDING.raw_avalanche_staked` (API) | **External** — staking data |
| `fact_avalanche_validator_rewards_silver` | `PROD_LANDING.raw_avalanche_validator_rewards` (API) | **External** — staking data |
| `fact_avalanche_token_unlocks_silver` | Hardcoded `GENERATOR`/`VALUES` | **Seed CSV** candidate |
| `fact_avalanche_fundamental_data` | Chain protocol data macro | **External** — chain protocol layer |

#### Dimension/Reference Data

| Legacy Model | Source | Classification |
|-------------|--------|----------------|
| `dim_avalanche_bots` | `fact_avalanche_daily_sleep` | **Derivation** — dimension |
| `dim_avalanche_contract_addresses` | `fact_avalanche_decoded_events` | **Derivation** — dimension |
| `dim_avalanche_current_balances` | `fact_avalanche_address_balances_by_token` | **Derivation** — dimension |
| `dim_avalanche_sybil_address` | `fact_avalanche_transactions_v2` | **Derivation** — dimension |
| `fact_avalanche_stablecoin_contracts` | Hardcoded contract list | **Seed CSV** (migrated to `protocol_contracts_seed.csv`) |

### Dependency Chain for Metrics Parity

```
Gold events/traces ──▶ decoded events (BOTTLENECK) ──▶ token transfers / stablecoins / bridge ──▶ ez_metrics
```

---

## Phase 2: RAW Layer

### Forbidden Pattern Scan: CLEAN

| Pattern | Result |
|---------|--------|
| `null::` (NULL padding) | None found |
| `lower()` | None found |
| `::date as` / `* 1e9` / `md5(` / `concat_ws` (computed columns) | None found |

### RAW Schema.yml Drift (P2)

The RAW blocks schema.yml is out of sync with the SQL:

| In SQL but not in schema.yml | In schema.yml but not in SQL |
|------------------------------|------------------------------|
| `total_difficulty` | `withdrawals` |
| `block_gas_cost` | `withdrawals_root` |
| `block_extra_data` | `requests_hash` |
| `ext_data_hash` | |
| `ext_data_gas_used` | |
| `updated_at` | |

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

| Fact Type | Expression | Domain | Correct? |
|-----------|-----------|--------|----------|
| **blocks** | `object_construct_keep_null('c_chain_data', ...)` | `c_chain_data` (4 fields) | YES — C-Chain specific block headers |
| **transactions** | `null::variant` | None | YES — L1, no L2 fees or blobs |
| **events** | `null::variant` | None | YES — no chain-specific event fields |
| **traces** | `null::variant` | None | YES — no chain-specific trace fields |

**Verification:** `additional_chain_metadata` is NOT in any source_row_hash computation. No stale override columns found.

### Unique Keys: All Correct

blocks=`"block_number"`, transactions=`"transaction_hash"`, events=`["transaction_hash", "event_index"]`, traces=`["transaction_hash", "trace_index"]`

---

## Phase 4: Silver Layer

All 4 Silver models `enabled=false`. Correct for Flipside L1 with no genesis tack-ins. Gold reads directly from Bronze.

---

## Phase 5: Gold Layer

### Configuration: All Correct

All 4 Gold models have: `materialized="incremental"`, `incremental_strategy="merge"`, `cluster_by=["block_date"]`, `snowflake_warehouse='NEXTGEN_AVALANCHE_SMALL'`, `pre_hook=[dynamic_warehouse_prehook(...)]`.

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

- NULL-padded: `withdrawals`, `withdrawals_root`, `requests_hash` (not available for Avalanche)
- Builder defaults: `'Unknown'`, `'Non-Censoring'`, `'Unknown'`, `'Block Proposer'` (no MEV builder infrastructure)
- `additional_chain_metadata` passthrough with `c_chain_data` domain from Bronze

### No Stale Columns

No `has_override`, `override_event_type`, `override_decoded_log` anywhere in the chain.

---

## Phase 6: Schema.yml

All 4 layers have schema.yml. `additional_chain_metadata` documented in all Bronze and Gold schema.yml with chain-specific context. Gold has `equal_rowcount` tests against Bronze for all 4 fact types.

---

## Phase 7: Project Config + Seeds

- **dbt_project.yml:** `enabled: true`, `fact_types: ["blocks", "events", "traces", "transactions"]`
- **Chain seed:** layer-1, smart-contracts, chain_id 43114, AVAX/18
- **Protocol contracts:** 20 entries (stablecoins + treasury). All protocol_codes exist in `protocols_seed.csv`.

---

## Phase 8: Cross-Chain Consistency (vs Ethereum Reference)

| Area | Ethereum | Avalanche | Justified? |
|------|----------|-----------|-----------|
| Bronze TX `additional_chain_metadata` | `blobs` + `eip7702` domains | `null::variant` | YES — no EIP-4844/7702 |
| Bronze blocks `additional_chain_metadata` | `null::variant` | `c_chain_data` domain | YES — C-Chain fields |
| Bronze blocks hash field count | 12 (incl. builders) | 8 (no builders) | YES — no MEV |
| Gold blocks builder columns | Real from builder_tags | Hardcoded defaults | YES — no MEV |
| Gold blocks `total_difficulty` | NULL-padded | Real | YES — Flipside provides for Avalanche |
| Gold blocks `withdrawals` | Real (post-merge) | NULL-padded | YES — Avalanche has no staking withdrawals |
| Gold TX source | Silver (genesis UNION) | Bronze (direct) | YES — no genesis tack-in |
| Gold TX 24-col schema | Matches | Matches | YES |
| Gold events schema | Matches | Matches | YES |

No unjustified differences.

---

## Issues

| Sev | Issue | Detail |
|-----|-------|--------|
| P2 (Doc) | **RAW blocks schema.yml drift.** 6 columns in SQL not in schema.yml (`total_difficulty`, `block_gas_cost`, `block_extra_data`, `ext_data_hash`, `ext_data_gas_used`, `updated_at`). 3 columns in schema.yml not in SQL (`withdrawals`, `withdrawals_root`, `requests_hash`). | Cosmetic — schema.yml needs sync |
| P2 (Info) | **No true data gaps.** All ~44 legacy models traced to Flipside sources already captured in Gold. Bottleneck for metrics parity is decoded events layer, not core pipeline. | Informational |

---

## Changes from Previous Report (2026-01-29)

| Item | Previous | Current |
|------|----------|---------|
| Override columns | Flagged as missing | N/A — replaced by `additional_chain_metadata` pattern |
| Silver schema.yml | Missing | Present (deprecated notice) |
| Protocol seeds | 13 missing | All validated |
| Tests | None | Gold rowcount tests present |
| `additional_chain_metadata` | Not assessed | Fully validated (blocks: `c_chain_data`, others: NULL) |

---

*Generated by `/validate-final-chain-migration Avalanche`*
