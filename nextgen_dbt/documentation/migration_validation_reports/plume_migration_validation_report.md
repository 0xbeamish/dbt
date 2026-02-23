# Chain Migration Validation Report: Plume

## Summary
- **Migration Date:** 2026-02-13
- **Validation Date:** 2026-02-20 (re-validation, post-refactor)
- **Validator:** @claude_migration
- **Status:** PASS
- **Reference Chain:** Ink (Goldsky OP Stack)

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 0. Orientation | ✅ | Goldsky parquet, Arbitrum Nitro L2, Silver events active |
| 1. Legacy Completeness | ✅ | 14 legacy models; 3 core fact types migrated; no true data gaps |
| 2. RAW Layer | ✅ | No forbidden patterns (NULL padding, LOWER, computed columns) |
| 3. Bronze Layer | ✅ | `additional_chain_metadata` correct; no stale override columns |
| 4. Silver Layer | ✅ | Events active (LEFT JOIN); blocks/transactions deprecated |
| 5. Gold Layer | ✅ | Config correct; `gold_columns()` macro; 24-col txns / 27-col events / 41-col blocks |
| 6. Schema.yml | ✅ | All 4 layers present with tests and documentation |
| 7. Project Config + Seeds | ✅ | Chain enabled, 3 fact types, 25 protocol contracts, 13 protocol codes |
| 8. Cross-Chain Consistency | ✅ | Matches Ink reference; differences justified (Arbitrum Nitro vs OP Stack) |

---

## Phase 0: Orientation

| Property | Value |
|----------|-------|
| **Provider** | Goldsky (parquet) |
| **VM Type** | EVM |
| **Chain Type** | Layer 2 (Arbitrum Nitro) |
| **Settlement** | Ethereum (chain_id: 1) |
| **DA Layer** | DAC |
| **Chain ID** | 98866 (eip155:98866) |
| **Native Token** | PLUME (18 decimals) |
| **Fact Types** | blocks, events, transactions (no traces) |
| **Warehouse** | `NEXTGEN_PLUME_SMALL` / `NEXTGEN_PLUME_XL` |
| **Reference Chain** | Ink (Goldsky OP Stack L2) |

**Silver Layer Status:**

| Model | Status | Reason |
|-------|--------|--------|
| `silver_plume_blocks` | Deprecated (`enabled=false`) | Gold reads Bronze directly |
| `silver_plume_transactions` | Deprecated (`enabled=false`) | Gold reads Bronze directly |
| `silver_plume_events` | **Active** | Goldsky logs lack `tx_from_address`/`tx_to_address`; LEFT JOIN to transactions |

**Key difference vs Ink:** Plume is Arbitrum Nitro (not OP Stack). L1 fee field sets differ: Plume has `receipt_l1_block_number` (Arbitrum-specific), lacks `l1_blob_base_fee_scalar`/`l1_base_fee_scalar` (OP Stack post-Ecotone fields).

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Legacy Model Inventory

**Location:** `models/staging/plume/` (14 SQL files)

| Category | Models | Classification | Nextgen Placement |
|----------|--------|---------------|-------------------|
| **Core transactions** | `fact_plume_transactions` | ✅ Migrated | `gold_plume_transactions` |
| **Core events** | `fact_plume_events`, `fact_plume_decoded_events` | ✅ Migrated | `gold_plume_events` |
| **Stablecoin suite** (3) | addresses, balances, supply | Derivation | Decoded events layer (post-Gold) |
| **RWA suite** (3) | addresses, balances, supply | Derivation | Decoded events layer (post-Gold) |
| **Token transfers** | `fact_plume_token_transfers` | Derivation | Decoded events layer (post-Gold) |
| **Address metrics** (3) | balances, credits, debits | Derivation | Analytics/metrics layer |
| **Fundamental metrics** | `fact_plume_fundamental_metrics` | Derivation | Cross-chain pipeline |

**Additional legacy (not in scope):**
- 10 Morpho protocol models in `models/staging/morpho/plume/`
- 3 project-level models in `models/projects/plume/core/`

### Data Gap vs Derivation — Source Tracing

**No true data gaps found.** All 14 legacy models trace to the same 3 Goldsky parquet sources (blocks, transactions, logs) which are fully ingested in the nextgen Gold layer.

| Ultimate Source | Legacy Models Using It | In Gold? |
|----------------|----------------------|----------|
| `raw_plume_mainnet_transactions_parquet` | transactions, address metrics, fundamental metrics | ✅ `gold_plume_transactions` |
| `raw_plume_mainnet_logs_parquet` | events, decoded events, stablecoin suite, RWA suite, token transfers | ✅ `gold_plume_events` |
| `raw_plume_mainnet_blocks_parquet` | fundamental metrics (block counts) | ✅ `gold_plume_blocks` |

**Dependency chain for metrics parity:** Gold → decoded events (bottleneck) → transfers/RWA/stablecoin → metrics layer. The bottleneck is the decoded events layer, not the core pipeline.

---

## Phase 2: RAW Layer Validation

### Forbidden Pattern Scan

| Pattern | Result |
|---------|--------|
| `null::` in RAW models | ✅ None found |
| `lower(` in RAW models | ✅ None found |
| `::date as` / `md5(` / `concat_ws` in RAW models | ✅ None found |

### RAW Field Extraction

| Model | Fields | Source Table |
|-------|--------|-------------|
| `raw_plume_blocks` | 19 parquet fields + 2 audit timestamps | `raw_plume_mainnet_blocks_parquet` |
| `raw_plume_transactions` | 26 parquet fields + 2 audit timestamps | `raw_plume_mainnet_transactions_parquet` |
| `raw_plume_events` | 10 parquet fields + 2 audit timestamps | `raw_plume_mainnet_logs_parquet` |

All RAW models use pure type casting (`parquet_raw:key::type`), preserve source field names, and include deduplication via `qualify row_number()`.

### Goldsky Phantom Column Check

No phantom columns detected. All extracted `parquet_raw:key` fields correspond to standard Goldsky EVM parquet schema. Plume's unique `total_difficulty` and `receipt_l1_block_number` fields are legitimate Arbitrum Nitro additions.

---

## Phase 3: Bronze Layer Validation

### Standard Transformation Checklist

| Transformation | blocks | transactions | events |
|----------------|--------|-------------|--------|
| `LOWER()` on addresses | ✅ `miner` | ✅ `transaction_hash`, `from_address`, `to_address` | ✅ `transaction_hash`, `contract_address` |
| `block_timestamp::date as block_date` | ✅ | ✅ | ✅ |
| `gold_chains_metadata` cross join | ✅ | ✅ | ✅ |
| `md5(concat_ws(...))` source_row_hash | ✅ | ✅ | ✅ |
| `source_unique_id` (from `id`) | ✅ | ✅ | ✅ |

### `additional_chain_metadata` Deep Dive

| Model | Expression | Domains | Assessment |
|-------|-----------|---------|------------|
| **blocks** | `null::variant` | None | ✅ Correct — no chain-specific block fields for Plume |
| **events** | `null::variant` | None | ✅ Correct — no chain-specific event fields |
| **transactions** | `object_construct_keep_null(...)` | `l1_settlement_data`, `blobs` | ✅ Correct for Arbitrum Nitro L2 |

**`l1_settlement_data` domain fields (transactions):**

| Field | Source | Notes |
|-------|--------|-------|
| `l1_fee` | `receipt_l1_fee` | May be NULL/empty — Arbitrum Nitro embeds L1 cost in `tx_fee` |
| `l1_gas_used` | `receipt_l1_gas_used` | Arbitrum-specific |
| `l1_gas_price` | `receipt_l1_gas_price` | Arbitrum-specific |
| `l1_fee_scalar` | `receipt_l1_fee_scalar` | Pre-Ecotone scalar |
| `l1_blob_base_fee` | `receipt_l1_blob_base_fee` | Blob pricing |
| `l1_block_number` | `receipt_l1_block_number` | Arbitrum-unique: L1 block reference |

**`blobs` domain fields (transactions):**

| Field | Source |
|-------|--------|
| `max_fee_per_blob_gas` | `max_fee_per_blob_gas` |

**Hash exclusion verified:** `additional_chain_metadata` VARIANT is NOT in `source_row_hash` computation. Hash uses underlying source fields directly (l1_fee_converted, l1_gas_used_converted, etc.). ✅

### Stale Override Columns

```
grep -rn "has_override|override_event_type|override_decoded_log" → No matches
```
✅ All stale override columns removed. Replaced by `additional_chain_metadata` pattern.

### Unique Key Validation

| Table | Config | Expected | Status |
|-------|--------|----------|--------|
| blocks | `"block_number"` | String | ✅ |
| transactions | `"transaction_hash"` | String | ✅ |
| events | `["transaction_hash", "event_index"]` | Array | ✅ |

---

## Phase 4: Silver Layer Validation

### Silver Status

| Model | Status | Gold reads from |
|-------|--------|----------------|
| `silver_plume_blocks` | `enabled=false` | Bronze ✅ |
| `silver_plume_transactions` | `enabled=false` | Bronze ✅ |
| `silver_plume_events` | **Active** | Silver ✅ |

### Active Silver Events — Enrichment

- **JOIN type:** `LEFT JOIN` to `bronze_plume_transactions` ✅
- **Join keys:** `transaction_hash` + `block_number` ✅
- **Enriched fields from transactions:**
  - `t.origin_function_signature` ✅
  - `t.tx_succeeded` ✅
  - `lower(t.from_address)` → `tx_from_address` ✅
  - `lower(t.to_address)` → `tx_to_address` ✅

### `additional_chain_metadata` Passthrough

`e.additional_chain_metadata` — direct passthrough from Bronze ✅

### Hash Chaining

```sql
md5(concat_ws('|',
    e.source_row_hash,           -- Bronze hash chained ✅
    coalesce(lower(t.to_address), ''),
    coalesce(lower(t.from_address), ''),
    coalesce(t.origin_function_signature, ''),
    coalesce(t.tx_succeeded::varchar, '')
))
```

✅ Chains Bronze hash with enriched transaction fields. Does not serialize VARIANT.

---

## Phase 5: Gold Layer Validation

### Configuration Check

| Config | blocks | transactions | events |
|--------|--------|-------------|--------|
| `materialized="incremental"` | ✅ | ✅ | ✅ |
| `incremental_strategy="merge"` | ✅ | ✅ | ✅ |
| `cluster_by=["block_date"]` | ✅ | ✅ | ✅ |
| `snowflake_warehouse='NEXTGEN_PLUME_SMALL'` | ✅ | ✅ | ✅ |
| `dynamic_warehouse_prehook(...)` | ✅ | ✅ | ✅ |

### Gold Column Schema

| Model | Method | Columns | Status |
|-------|--------|---------|--------|
| **transactions** | `gold_columns('evm', 'transactions')` macro | 24 | ✅ Matches canonical schema |
| **events** | `gold_columns('evm', 'events')` macro | 27 | ✅ Matches canonical schema |
| **blocks** | Manual column list with NULL-padding | 41 | ✅ Matches `gold_schema.sql` evm.blocks |

### Gold Transactions — `additional_chain_metadata` VARIANT

Gold transactions passes through `additional_chain_metadata` as a VARIANT column (column 21 of 24). Downstream consumers can extract `l1_fee` via: `additional_chain_metadata:l1_settlement_data:l1_fee::float`.

**Note:** Per Arbitrum validation log entry, Nitro embeds L1 cost in `tx_fee` rather than exposing a separate `l1_fee` receipt field. The `l1_settlement_data` domain fields may contain NULLs or empty values. This is architecturally correct — same pattern as Arbitrum mainnet.

### Gold Blocks — NULL-Padded Columns

| Column | Value | Reason |
|--------|-------|--------|
| `mix_hash` | `null::varchar` | Not in Goldsky parquet |
| `blob_gas_used` | `null::number(38,0)` | EIP-4844 not supported on Plume |
| `excess_blob_gas` | `null::number(38,0)` | EIP-4844 not supported on Plume |
| `uncle_blocks` | `null::variant` | Not in Goldsky parquet |
| `receipts_root` | `null::varchar` | Not in Plume Goldsky source |
| `parent_beacon_block_root` | `null::varchar` | Ethereum-specific |
| `withdrawals` | `null::variant` | Ethereum-specific |
| `withdrawals_root` | `null::varchar` | Not in Plume Goldsky source |
| `requests_hash` | `null::varchar` | Not in Goldsky parquet |

Builder enrichment defaults: `'Unknown'`, `'Non-Censoring'`, `'Unknown'`, `'Block Proposer'` (Plume is L2, no MEV builder data) ✅

### Stale Columns in Gold

No stale columns found. No `has_override`, `override_event_type`, `override_decoded_log`, or separate `builder_entity`/`builder_category` in transactions. ✅

---

## Phase 6: Schema.yml Validation

### File Existence

| Layer | File | Present |
|-------|------|---------|
| RAW | `raw/schema.yml` | ✅ |
| Bronze | `bronze/schema.yml` | ✅ |
| Silver | `silver/schema.yml` | ✅ |
| Gold | `gold/schema.yml` | ✅ |

### `additional_chain_metadata` Documentation

- **Bronze blocks schema.yml:** "Chain-specific metadata - NULL for Plume blocks" ✅
- **Bronze transactions schema.yml:** "VARIANT object with L1 settlement data, blob pricing, and other chain-specific fields" ✅
- **Bronze events schema.yml:** "Chain-specific metadata - NULL for Plume events" ✅
- **Silver events schema.yml:** "Chain-specific metadata - NULL for Plume events (passed through from Bronze)" ✅
- **Gold schema.yml:** Documented in all 3 models ✅

### Test Definitions

| Test Type | Coverage |
|-----------|----------|
| `dbt_utils.equal_rowcount` | Bronze→RAW (all 3), Gold blocks→Bronze, Gold txns→Bronze, Gold events→Silver ✅ |
| `timestamp_range_match` | Bronze→RAW (all 3), Silver events→Bronze ✅ |
| `relationships` (FK) | Bronze blocks→RAW, Bronze txns→RAW, Gold blocks→Bronze, Gold txns→Bronze ✅ |
| `not_null` | Bronze blocks `block_number`, Bronze txns `transaction_hash`, Bronze events `transaction_hash`, Silver events `transaction_hash` ✅ |
| `compare_to_legacy` | Gold transactions + Gold events (disabled by default, enabled via `run_legacy_comparison` var) ✅ |

---

## Phase 7: Project Config + Seeds

### dbt_project.yml

```yaml
- name: "plume"
  model_ref: "gold_plume"
  enabled: true
  fact_types: ["blocks", "events", "transactions"]  # No traces available for Plume
```
✅ Enabled, correct fact types (no traces — Goldsky doesn't provide for Plume).

### Chain Seed

`chains_seed.csv` entry verified:
- `chain_id_number`: 98866 ✅
- `native_token_symbol`: PLUME (18 decimals) ✅
- `chain_type`: layer-2 ✅
- `tech_stack`: arbitrum-nitro ✅
- `da_layer`: dac ✅
- `settlement_chain_id`: 1 (Ethereum) ✅
- `block_explorer_url`: https://explorer.plume.org ✅
- `coingecko_id`: plume ✅

### Protocol Contracts

- **25 contracts** in `protocol_contracts_seed.csv` across 13 protocol codes
- All 13 protocol codes exist in `protocols_seed.csv`: ✅
  - circle, elixir, fx_protocol, matrixdock, midas_rwa, nest_credit, pay_usd, plume, resolv_labs, stargate, superstate, tether, yieldfi

---

## Phase 8: Cross-Chain Consistency (vs Ink)

### Gold Schema Comparison

| Model | Plume | Ink | Match |
|-------|-------|-----|-------|
| Transactions | `gold_columns('evm', 'transactions')` — 24 cols | `gold_columns('evm', 'transactions')` — 24 cols | ✅ Identical |
| Events | `gold_columns('evm', 'events')` — 27 cols | `gold_columns('evm', 'events')` — 27 cols | ✅ Identical |
| Blocks | Manual list — 41 cols | Manual list — 41 cols | ✅ Same pattern |

### Bronze `additional_chain_metadata` Comparison

| Domain | Plume (Arbitrum Nitro) | Ink (OP Stack) | Justified? |
|--------|----------------------|----------------|------------|
| `l1_settlement_data` | 6 fields: `l1_fee`, `l1_gas_used`, `l1_gas_price`, `l1_fee_scalar`, `l1_blob_base_fee`, `l1_block_number` | 7 fields: `l1_fee`, `l1_gas_used`, `l1_gas_price`, `l1_fee_scalar`, `l1_blob_base_fee`, `l1_blob_base_fee_scalar`, `l1_base_fee_scalar` | ✅ Different L2 stacks |
| `blobs` | `max_fee_per_blob_gas` | `max_fee_per_blob_gas` | ✅ Identical |

**Differences explained:**
- Ink has `l1_blob_base_fee_scalar` + `l1_base_fee_scalar` (OP Stack post-Ecotone Bedrock fields)
- Plume has `l1_block_number` (Arbitrum Nitro provides L1 block reference in receipts)
- Both missing fields are not available in the other's parquet — provider-correct

### Silver Events Comparison

| Aspect | Plume | Ink | Match |
|--------|-------|-----|-------|
| JOIN type | LEFT JOIN | LEFT JOIN | ✅ |
| Enrichment | tx_from, tx_to, origin_fn_sig, tx_succeeded | tx_from, tx_to, origin_fn_sig, tx_succeeded | ✅ |
| Hash chaining | `e.source_row_hash` + enriched fields | `e.source_row_hash` + enriched fields | ✅ |
| `additional_chain_metadata` | Passthrough from Bronze | Passthrough from Bronze | ✅ |

### Bronze Blocks/Events Comparison

Both chains use identical patterns:
- `null::variant as additional_chain_metadata` on both blocks and events ✅
- Same hex-to-number conversions via `goldsky_hex_to_number` ✅
- Same `source_unique_id` from `id` field ✅
- Same topic parsing pattern for events (comma-separated string → array) ✅

---

## Issues Found

No blocking issues. Informational items only:

| Sev | Issue |
|-----|-------|
| P2 (Info) | **No traces.** Goldsky does not provide traces parquet for Plume. `fact_types` correctly excludes traces. |
| P2 (Info) | **Arbitrum Nitro `l1_fee` may be NULL.** Per Arbitrum validation (log entry), Nitro embeds L1 cost in `tx_fee`; no separate `l1_fee` receipt field. `l1_settlement_data` domain fields are packed per convention (key exists in parquet) but values may be empty. |
| P2 (Info) | **RAW unique_key array format.** RAW blocks/transactions use array format (`["block_number"]`) while Bronze/Gold use string (`"block_number"`). Functionally equivalent in dbt merge strategy — cosmetic only. |

---

## Unmigrated Models (for tracking)

### Derivation Layer (depends on decoded events — bottleneck)
- `fact_plume_stablecoin_addresses/balances/supply` (stablecoin suite)
- `fact_plume_rwa_addresses/balances/supply` (RWA suite)
- `fact_plume_token_transfers`
- `fact_plume_decoded_events`

### Analytics/Metrics Layer (depends on derivation layer)
- `fact_plume_address_balances/credits/debits`
- `fact_plume_fundamental_metrics`
- `ez_plume_metrics`, `ez_plume_metrics_by_symbol`

### Protocol-Specific (separate pipeline)
- 10 Morpho protocol models in `models/staging/morpho/plume/`
