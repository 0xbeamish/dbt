# Gnosis NextGen Migration Validation Report (God PR Re-validation)

**PR:** #3079 (`akhil/nextgen-god-branch`)
**Date:** 2026-02-18
**Validator:** Claude Code (automated)
**Reference chain:** Ethereum (Flipside L1)
**Previous report:** 2026-02-11 (pre-refactor) — superseded by this report

---

## Chain Context

| Attribute | Value |
|-----------|-------|
| Provider | Flipside (Flipside OSS) |
| Chain type | L1 (layer-1, smart-contracts) |
| Chain ID | 100 (eip155:100) |
| Native token | XDAI (18 decimals) |
| Silver status | All 4 deprecated (enabled=false) |
| Special patterns | AUTHOR field packed into `additional_chain_metadata:consensus` (xDai block author) |
| **Operational status** | **DISABLED — Flipside dropped Gnosis data source** |

---

## Phase Results Summary

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 1 | Legacy completeness | **PASS** | ~28 legacy models traced; no true data gaps in core pipeline |
| 2 | RAW layer | **PASS** | Clean — no forbidden patterns (previous NULL-padding issue fixed) |
| 3 | Bronze layer | **PASS** | All transforms correct; `additional_chain_metadata` properly implemented |
| 4 | Silver layer | **PASS** | All 4 deprecated; correct for Flipside L1 with no genesis |
| 5 | Gold layer | **PASS** | 24-col transactions, l1_fee extraction, cluster_by, warehouse config |
| 6 | Schema.yml | **PASS** | All layers have schema.yml; tests present |
| 7 | Project config + seeds | **PASS** | Disabled (Flipside dropped source); protocol contracts validated |
| 8 | Cross-chain consistency | **PASS** | Matches Ethereum reference with justified differences |

**Overall: PASS (validation) · DISABLED (models `enabled: false` — Flipside dropped data source)**

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Inventory

- **Staging (gnosis):** 5 models in `models/staging/gnosis/`
- **Staging (gnosispay):** 1 model in `models/staging/gnosispay/`
- **Staging (spark/gnosis):** 3 models in `models/staging/spark/gnosis/`
- **Projects (gnosis):** 1 model in `models/projects/gnosis/core/`
- **Projects (gnosispay):** 4 models in `models/projects/gnosispay/core/`
- **Projects (balancer/gnosis):** 5 models in `models/projects/balancer/raw/v2/gnosis/`
- **Projects (aave/gnosis):** 6 models in `models/projects/aave/raw/gnosis/`
- **Projects (chainlink/gnosis):** 6 models in `models/projects/chainlink/raw/gnosis/`
- **Metrics:** 1 model in `models/metrics/revenue/`
- **Nextgen:** 4 core fact types (blocks, transactions, events, traces) — all present

### Source Tracing Results

Every legacy model was traced to its ultimate source. **No true data gaps exist in the core pipeline.**

#### Decoded Events Layer (post-Gold)

| Legacy Model | Ultimate Source | Classification |
|-------------|----------------|----------------|
| `fact_balancer_v2_gnosis_swaps` | `GNOSIS_FLIPSIDE_OSS.ez_decoded_event_logs` | **Derivation** — decoded events layer |
| `fact_balancer_v2_gnosis_pool_metadata` | `GNOSIS_FLIPSIDE_OSS.ez_decoded_event_logs` | **Derivation** — decoded events layer |
| `fact_balancer_v2_gnosis_PoolBalanceChanged_evt` | `GNOSIS_FLIPSIDE_OSS.ez_decoded_event_logs` | **Derivation** — decoded events layer |
| `fact_balancer_v2_gnosis_swap_fee_changes` | `GNOSIS_FLIPSIDE_OSS.ez_decoded_event_logs` | **Derivation** — decoded events layer |
| `fact_aave_v3_gnosis_deposits_borrows_int` | `GNOSIS_FLIPSIDE_OSS.ez_decoded_event_logs` | **Derivation** — decoded events layer |
| `fact_aave_v3_gnosis_reserve_factor_revenue` | `GNOSIS_FLIPSIDE_OSS.ez_decoded_event_logs` | **Derivation** — decoded events layer |
| `fact_aave_v3_gnosis_ecosystem_incentives` | `aave_v3_ecosystem_incentives()` macro | **Derivation** — decoded events layer |
| `fact_aave_v3_gnosis_liquidation_revenue` | `aave_liquidation_revenue()` macro | **Derivation** — decoded events layer |
| `fact_chainlink_gnosis_direct_rewards_daily` | `GNOSIS_FLIPSIDE_OSS.ez_decoded_event_logs` | **Derivation** — decoded events layer |
| `fact_chainlink_gnosis_ocr_reward_transmission_logs` | `GNOSIS_FLIPSIDE_OSS.ez_decoded_event_logs` | **Derivation** — decoded events layer |

#### Token Transfer Layer (post-Gold)

| Legacy Model | Ultimate Source | Classification |
|-------------|----------------|----------------|
| `fact_gnosispay_transfers` | `GNOSIS_FLIPSIDE_OSS.ez_token_transfers` | **Derivation** — token transfers layer |
| `fact_chainlink_gnosis_fm_reward_daily` | `GNOSIS_FLIPSIDE_OSS.ez_token_transfers` | **Derivation** — token transfers layer |
| `fact_chainlink_gnosis_ocr_reward_daily` | `GNOSIS_FLIPSIDE_OSS.ez_token_transfers` | **Derivation** — token transfers layer |

#### Analytics/Metrics Layer

| Legacy Model | Ultimate Source | Classification |
|-------------|----------------|----------------|
| `fact_gnosis_blocks` | `GNOSIS_FLIPSIDE_OSS.fact_blocks` | **Derivation** — data in Gold blocks |
| `fact_gnosis_daa_txns_gas_gas_usd` | `GNOSIS_FLIPSIDE_OSS.fact_transactions` + prices | **Derivation** — analytics layer |
| `agg_daily_gnosis_revenue` | `fact_gnosis_blocks` + prices | **Derivation** — metric aggregation |
| `fact_balancer_v2_gnosis_tvl_by_pool_and_token` | Pool balance events + prices | **Derivation** — TVL analytics |
| `ez_gnosis_metrics` | 6+ upstream refs (DAA, revenue, DeFiLlama, CoinGecko, GitHub) | **Derivation** — dashboard aggregation |
| `ez_gnosispay_metrics` (4 variants) | `fact_gnosispay_transfers` | **Derivation** — protocol metrics |

#### External Data Sources

| Legacy Model | Source System | Classification |
|-------------|--------------|----------------|
| `fact_gnosis_hourly_prices` | `DUNE_PRICES.hour` | **External** — Dune price feed |
| `fact_gnosis_daily_dex_volumes` | `dune_dex_volumes()` macro | **External** — Dune DEX volumes |
| `fact_gnosis_rolling_active_addresses` | `rolling_active_addresses()` macro | **External** — rolling metrics |
| `raw_aave_v3_gnosis_rpc_data` | `PROD_LANDING.raw_aave_v3_gnosis_borrows_deposits_revenue` | **External** — RPC extraction |
| `raw_spark_gnosis_rpc_data` | `PROD_LANDING.raw_spark_gnosis_borrows_deposits` | **External** — RPC extraction |
| `fact_aave_v3_gnosis_flashloan_fees` | `GNOSIS_FLIPSIDE_DEFI.ez_lending_flashloans` (DISABLED) | **External** — provider gap |

#### Seed/Hardcoded Data

| Legacy Model | Source | Classification |
|-------------|--------|----------------|
| `dim_chainlink_gnosis_ocr_operator_admin_meta` | Hardcoded `VALUES` (14 nodes) | **Seed CSV** candidate |
| `dim_chainlink_gnosis_price_feeds_oracle_addresses` | Hardcoded `VALUES` (52+ price pairs) | **Seed CSV** candidate |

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

### Previous Report Issue: RESOLVED

The 2026-02-11 report flagged NULL-padding in RAW blocks (6 cols) and RAW transactions (5 cols). **This has been fixed:**
- RAW blocks now reads `blob_gas_used`, `excess_blob_gas`, `parent_beacon_block_root`, `withdrawals`, `withdrawals_root`, `requests_hash` directly from the Flipside source (real columns, may contain NULLs naturally)
- RAW transactions correctly omits blob/EIP-7702 columns entirely (with explanatory comments)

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
| **blocks** | `object_construct_keep_null('consensus', object_construct_keep_null('author', rb.author))` | `consensus` (1 field) | YES — xDai consensus block author |
| **transactions** | `null::variant` | None | YES — L1, no L2 fees or blobs in Bronze |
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

All 4 Gold models have: `materialized="incremental"`, `incremental_strategy="merge"`, `cluster_by=["block_date"]`, `snowflake_warehouse='NEXTGEN_GNOSIS_SMALL'`, `pre_hook=[dynamic_warehouse_prehook(...)]`.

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

- Passes through `blob_gas_used`, `excess_blob_gas`, `parent_beacon_block_root`, `withdrawals`, `withdrawals_root`, `requests_hash` from Bronze (real source data, may be NULL naturally)
- Builder defaults: `'Unknown'`, `'Non-Censoring'`, `'Unknown'`, `'Block Proposer'` (no MEV builder infrastructure)
- `additional_chain_metadata` passthrough with `consensus` domain from Bronze
- `block_burn` carried from Bronze (gas_used * base_fee_per_gas)

### No Stale Columns

No `has_override`, `override_event_type`, `override_decoded_log` anywhere in the chain.

---

## Phase 6: Schema.yml

All 4 layers have schema.yml. `additional_chain_metadata` documented in all Bronze and Gold schema.yml with chain-specific context.

### Tests

| Test | Present? |
|------|----------|
| Gold `equal_rowcount` vs Bronze (all 4) | Yes |
| Bronze `equal_rowcount` vs RAW (all 4) | Yes |
| Bronze `timestamp_range_match` vs RAW (all 4) | Yes |
| Gold blocks `compare_to_legacy` (disabled by default) | Yes |

---

## Phase 7: Project Config + Seeds

- **dbt_project.yml (directory):** `+enabled: false` — Flipside dropped Gnosis data source
- **dbt_project.yml (CTE):** `enabled: false` — matches directory config
- **Chain seed:** layer-1, smart-contracts, chain_id 100, XDAI/18
- **Protocol contracts:** 7 entries (monerium x3: EURe V1/V2, GBPe; gnosis_pay x2: aggregator, sales; spark_fi x2: pool, oracle). All `protocol_code`s exist in `protocols_seed.csv`.

---

## Phase 8: Cross-Chain Consistency (vs Ethereum Reference)

| Area | Ethereum | Gnosis | Justified? |
|------|----------|---------|-----------:|
| Bronze blocks `additional_chain_metadata` | `null::variant` | `object_construct_keep_null('consensus', ...)` with `author` | YES — xDai consensus layer |
| Bronze TX `additional_chain_metadata` | `blobs` + `eip7702_delegation_data` domains | `null::variant` | YES — Gnosis has no EIP-4844/7702 |
| Bronze TX signature fields | `r`, `s`, `v`, `y_parity`, `access_list` | `y_parity`, `access_list` only | YES — Flipside doesn't provide R/S/V for Gnosis |
| Bronze blocks source_row_hash | Includes builder fields (12 fields) | 8 fields (no builders) | YES — no MEV on Gnosis |
| Gold blocks builder columns | Real from builder_tags lookup | Hardcoded defaults | YES — no MEV |
| Gold blocks `total_difficulty` | NULL-padded | Real (from Bronze) | YES — Flipside provides for Gnosis |
| Gold TX source | Silver (genesis UNION) | Bronze (direct) | YES — no genesis tack-in |
| Gold TX 24-col schema | Matches | Matches | YES |
| Gold events schema | Matches | Matches | YES |

No unjustified differences.

---

## Issues

| Sev | Issue | Detail |
|-----|-------|--------|
| P1 | **All models disabled.** Flipside dropped Gnosis data source ("rugpulled"). Pipeline code validated but cannot execute without upstream data. Must find alternative provider (Goldsky, Dune) to re-enable. | Operational — need provider migration |
| P2 (Info) | **Heavy specialty model set.** ~28 legacy models across 6 project areas (Balancer V2, Aave V3, Spark, Chainlink, Gnosis Pay, core metrics). All derivations of Gold data. No early stitching needed. | Informational |
| P2 (Info) | **No true data gaps.** All legacy models traced to Flipside sources already captured in Gold. Bottleneck for metrics parity is decoded events layer, not core pipeline. | Informational |

---

## Changes from Previous Report (2026-02-11)

| Item | Previous | Current |
|------|----------|---------|
| RAW NULL-padding | 6+5 cols flagged | FIXED — reads from source directly or omitted |
| Override columns | Flagged as missing | N/A — replaced by `additional_chain_metadata` pattern |
| Protocol contracts | 0/5 documented | All 7 validated (3 stablecoins + 2 Gnosis Pay + 2 Spark) |
| Protocol seeds | `gnosispay` missing | Present in `protocols_seed.csv` |
| `additional_chain_metadata` | Not assessed | Fully validated (blocks: `consensus.author`, others: NULL) |
| Enabled status | Enabled | **DISABLED** — Flipside dropped source |

---

*Generated by `/validate-final-chain-migration Gnosis`*
