# Sonic Chain NextGen Migration Validation Report

**Date**: 2026-02-25 (re-validated for God PR 8-phase format)
**Chain**: Sonic (chain_id=146)
**Provider**: Dune Analytics
**Chain Type**: L1
**Reference Chain**: Kaia (Dune L1 reference)
**Migration Type**: NEW chain (no legacy models)
**Validator**: Claude Code (static analysis)
**Total Files**: 21 (4 RAW + 4 Bronze + 4 Silver + 4 Gold + 4 schema.yml + 1 sources.yml)

---

## Phase Results

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Dune L1, 4 layers (RAW/Bronze/Silver/Gold), Silver deprecated, Kaia reference |
| 1 | Legacy Completeness & Data Gaps | PASS | No legacy models exist; new chain onboarding |
| 2 | RAW Layer | PASS | No forbidden patterns; clean type-cast passthrough |
| 3 | Bronze Layer | PASS (P2 doc) | All transformations correct; `additional_chain_metadata` properly packed per domain |
| 4 | Silver Layer | PASS | All 4 models `enabled=false`; Gold reads Bronze directly |
| 5 | Gold Layer | PASS (P2 doc) | 24-column schema via `gold_columns()` macro; `additional_chain_metadata` VARIANT passthrough |
| 6 | Schema.yml | PASS (P2 doc) | All 4 layers have schema.yml; 2 documentation drift issues found |
| 7 | Project Config + Seeds | PASS | `evm_chains_config`, `dbt_project.yml`, chains_seed, protocol_contracts all correct |
| 8 | Cross-Chain Consistency | PASS | Matches Kaia reference with justified Sonic-specific differences |

---

## Phase 0: Orientation

### Chain Context

- **Provider**: Dune Analytics
- **Chain Type**: L1 (layer-1 per chains_seed.csv)
- **Chain ID**: 146 (EIP-155)
- **Native Token**: S (18 decimals, coingecko_id=sonic-3)
- **Silver Status**: All 4 models DEPRECATED (`enabled=false`)
- **Special Patterns**: EIP-4844 blob fields + beacon block root in blocks (Sonic-specific vs Kaia)
- **Directory**: `nextgen_dbt/models/chains/evm/sonic/dune/`
- **Source Database**: `zksync_dune.sonic` (shared Dune database)

### Reference Chain

Kaia is the Dune L1 reference chain. Both are L1 chains on the Dune provider with:
- Same source database pattern (`zksync_dune`)
- Same Silver deprecation (Gold reads Bronze directly)
- Same `chain_specific_fees` domain in transactions `additional_chain_metadata`
- Kaia has `fee_payer` (delegated fee mechanism); Sonic does not

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Legacy Model Inventory

| Location | Files Found | Status |
|----------|-------------|--------|
| `models/staging/sonic/` | 0 (directory does not exist) | N/A |
| `models/projects/sonic/` | 0 (directory does not exist) | N/A |
| `models/**/sonic*.sql` | 0 | N/A |

**Sonic is a NEW chain onboarding** -- there are no legacy models to migrate. No data gap assessment required.

### Nextgen Model Inventory

| Layer | Models | Files |
|-------|--------|-------|
| RAW | 4 | `raw_sonic_blocks.sql`, `raw_sonic_transactions.sql`, `raw_sonic_events.sql`, `raw_sonic_traces.sql` |
| Bronze | 4 | `bronze_sonic_blocks.sql`, `bronze_sonic_transactions.sql`, `bronze_sonic_events.sql`, `bronze_sonic_traces.sql` |
| Silver | 4 (disabled) | `silver_sonic_blocks.sql`, `silver_sonic_transactions.sql`, `silver_sonic_events.sql`, `silver_sonic_traces.sql` |
| Gold | 4 | `gold_sonic_blocks.sql`, `gold_sonic_transactions.sql`, `gold_sonic_events.sql`, `gold_sonic_traces.sql` |
| Config | 5 | `sonic_sources.yml` + 4 `schema.yml` (raw, bronze, silver, gold) |

**Phase 1 Result: PASS**

---

## Phase 2: RAW Layer Validation

### Forbidden Pattern Scan

| Pattern | Found in RAW? | Status |
|---------|---------------|--------|
| `null::` (NULL padding) | NO | PASS |
| `lower(` (address normalization) | NO (only in comments) | PASS |
| `md5(` (row hashing) | NO | PASS |
| `concat_ws` (row hashing) | NO | PASS |
| `* 1e9` (unit conversion) | NO | PASS |
| `::date as` (computed dates) | YES -- type-cast passthrough only | PASS |

**Note on `::date as` in RAW**: The Dune source already provides `DATE`/`BLOCK_DATE` columns. The `::date as` in RAW is type enforcement (schema contract), not computation. This is the standard Dune RAW pattern also used in Kaia. **Not a violation.**

### Source YAML Validation

**File**: `nextgen_dbt/models/chains/evm/sonic/dune/raw/sonic_sources.yml`

| Field | Value | Expected | Status |
|-------|-------|----------|--------|
| Source name | `SONIC_DUNE` | `SONIC_DUNE` | PASS |
| Database | `zksync_dune` | `zksync_dune` (matches Kaia) | PASS |
| Schema | `sonic` | `sonic` | PASS |
| Table: blocks | Present | Required | PASS |
| Table: transactions | Present | Required | PASS |
| Table: logs | Present | Required (events equivalent) | PASS |
| Table: traces | Present | Required | PASS |

### Cross-Provider RAW Comparison (Sonic vs Kaia)

#### Blocks RAW

Sonic blocks RAW has **4 extra columns** vs Kaia:

| Column | Sonic | Kaia | Notes |
|--------|-------|------|-------|
| Core block header (TIME, NUMBER, GAS_*, SIZE, etc.) | YES | YES | Identical |
| Hash/address columns (HASH_HEX, MINER_HEX, etc.) | YES | YES | Identical |
| Merkle roots (STATE_ROOT_HEX, etc.) | YES | YES | Identical |
| `BLOB_GAS_USED` | **YES** | NO | Sonic EIP-4844 |
| `EXCESS_BLOB_GAS` | **YES** | NO | Sonic EIP-4844 |
| `PARENT_BEACON_BLOCK_ROOT` | **YES** | NO | Sonic beacon chain |
| `PARENT_BEACON_BLOCK_ROOT_HEX` | **YES** | NO | Sonic beacon chain |

All 4 extra columns correctly packed into `additional_chain_metadata` at Bronze.

#### Transactions RAW

Sonic transactions RAW is **missing 2 columns** vs Kaia:

| Column | Sonic | Kaia | Notes |
|--------|-------|------|-------|
| `fee_payer` / `fee_payer_hex` | NO | YES | Kaia-specific delegated fee |

Correctly documented in Sonic SQL comments. All other columns identical.

#### Events RAW / Traces RAW

Both identical between Sonic and Kaia (26 event columns, 36 trace columns).

**Phase 2 Result: PASS**

---

## Phase 3: Bronze Layer Validation

### Standard Transformation Checklist

| Transformation | `blocks` | `transactions` | `events` | `traces` | Status |
|----------------|----------|-----------------|----------|----------|--------|
| `LOWER()` on addresses | YES | YES | YES | YES | PASS |
| `CONVERT_TIMEZONE()` | YES | YES | YES | YES | PASS |
| `block_date` computation | `rb.DATE::date` | `rt.block_date::date` | `re.BLOCK_DATE::date` | `rt.BLOCK_DATE::date` | PASS |
| `gold_chains_metadata` cross join | YES (`chain='sonic'`) | YES | YES | YES | PASS |
| `md5(concat_ws(...))` row hash | YES | YES | YES | YES | PASS |
| `source_unique_id` | `lower(HASH_HEX)` | `hash_hex` | `md5(tx_hash+index)` | `md5(tx_hash+trace_addr)` | PASS |
| `additional_chain_metadata` | `object_construct` | `object_construct` | `null::variant` | `object_construct` | PASS |

### `additional_chain_metadata` Deep Dive (CRITICAL)

| Model | Expression | Domains | Status |
|-------|-----------|---------|--------|
| `bronze_sonic_blocks` | `object_construct_keep_null('consensus', ..., 'blobs', ..., 'beacon', ...)::variant` | consensus (difficulty, total_difficulty), blobs (blob_gas_used, excess_blob_gas), beacon (parent_beacon_block_root) | PASS |
| `bronze_sonic_transactions` | `object_construct_keep_null('chain_specific_fees', ...)` | chain_specific_fees (priority_fee_per_gas) | PASS |
| `bronze_sonic_events` | `null::variant` | None (no chain-specific event data) | PASS |
| `bronze_sonic_traces` | `object_construct_keep_null('trace_details', ...)::variant` | trace_details (call_type, address, code, refund_address) | PASS |

**Sonic blocks `additional_chain_metadata`:**
```sql
object_construct_keep_null(
    'consensus', object_construct_keep_null(
        'difficulty', rb.DIFFICULTY,
        'total_difficulty', rb.TOTAL_DIFFICULTY
    ),
    'blobs', object_construct_keep_null(
        'blob_gas_used', rb.BLOB_GAS_USED,
        'excess_blob_gas', rb.EXCESS_BLOB_GAS
    ),
    'beacon', object_construct_keep_null(
        'parent_beacon_block_root', lower(rb.PARENT_BEACON_BLOCK_ROOT_HEX)
    )
)::variant
```

**Sonic vs Kaia blocks comparison:**
- Kaia: `consensus` domain only (difficulty, total_difficulty)
- Sonic: `consensus` + `blobs` + `beacon` domains (Sonic has EIP-4844 and beacon chain support)
- **Correct**: Sonic packs additional upstream fields that Kaia does not have

**Sonic transactions `additional_chain_metadata`:**
```sql
object_construct_keep_null(
    'chain_specific_fees', object_construct_keep_null(
        'priority_fee_per_gas', rt.priority_fee_per_gas
    )
)
```

**Sonic vs Kaia transactions comparison:**
- Kaia: `chain_specific_fees` domain with `fee_payer` + `priority_fee_per_gas`
- Sonic: `chain_specific_fees` domain with `priority_fee_per_gas` only
- **Correct**: Sonic does not have Kaia's delegated fee mechanism

**Sonic traces `additional_chain_metadata`:**
```sql
object_construct_keep_null(
    'trace_details', object_construct_keep_null(
        'call_type', rt.CALL_TYPE,
        'address', lower(rt.ADDRESS_HEX),
        'code', rt.CODE_HEX,
        'refund_address', lower(rt.REFUND_ADDRESS_HEX)
    )
)::variant
```

This matches Kaia traces exactly. The `trace_details` domain stores EVM trace metadata for CREATE/SELFDESTRUCT/CALL subtypes.

### Stale Override Column Check

```
grep -rn "has_override|override_event_type|override_decoded_log" sonic/
```

**Result: 0 matches.** No stale override columns anywhere in Sonic models.

### Unique Key Validation

| Model | Expected | Actual | Status |
|-------|----------|--------|--------|
| `bronze_sonic_blocks` | `"block_number"` | `unique_key="block_number"` | PASS |
| `bronze_sonic_transactions` | `"transaction_hash"` | `unique_key="transaction_hash"` | PASS |
| `bronze_sonic_events` | `["transaction_hash", "event_index"]` | `unique_key=["transaction_hash", "event_index"]` | PASS |
| `bronze_sonic_traces` | `["transaction_hash", "trace_index"]` | `unique_key=["transaction_hash", "trace_index"]` | PASS |

**Phase 3 Result: PASS**

---

## Phase 4: Silver Layer Validation

### Silver Status

For Dune provider chains, Silver is deprecated for all 4 fact types. Gold reads Bronze directly.

| Model | `enabled=false` | Gold reads from | Status |
|-------|-----------------|-----------------|--------|
| `silver_sonic_blocks.sql` | YES | `bronze_sonic_blocks` | PASS |
| `silver_sonic_transactions.sql` | YES | `bronze_sonic_transactions` | PASS |
| `silver_sonic_events.sql` | YES | `bronze_sonic_events` | PASS |
| `silver_sonic_traces.sql` | YES | `bronze_sonic_traces` | PASS |

All Silver files contain the standard deprecation stub:
```sql
{{ config(enabled=false) }}
-- DEPRECATED: Silver layer has been eliminated for this model
select null as deprecated
```

**Justification**: Dune provides transaction addresses (`TX_FROM_HEX`, `TX_TO_HEX`) directly in event and trace logs. No Silver JOIN enrichment is needed (unlike Goldsky, where Silver performs address enrichment for events). This is the standard Dune pattern also used by Kaia and Sei.

**Phase 4 Result: PASS**

---

## Phase 5: Gold Layer Validation

### Configuration Check

| Check | `blocks` | `transactions` | `events` | `traces` | Expected | Status |
|-------|----------|----------------|----------|----------|----------|--------|
| `materialized` | `"incremental"` | `"incremental"` | `"incremental"` | `"incremental"` | `"incremental"` | PASS |
| `incremental_strategy` | `"merge"` | `"merge"` | `"merge"` | `"merge"` | `"merge"` | PASS |
| `cluster_by` | `["block_date"]` | `["block_date"]` | `["block_date"]` | `["block_date"]` | `["block_date"]` | PASS |
| `database` | `"GOLD"` | `"GOLD"` | `"GOLD"` | `"GOLD"` | `"GOLD"` | PASS |
| `schema` | `"SONIC"` | `"SONIC"` | `"SONIC"` | `"SONIC"` | `"SONIC"` | PASS |
| `snowflake_warehouse` | `NEXTGEN_SONIC_SMALL` | `NEXTGEN_SONIC_SMALL` | `NEXTGEN_SONIC_SMALL` | `NEXTGEN_SONIC_SMALL` | `NEXTGEN_SONIC_SMALL` | PASS |
| `pre_hook` | `dynamic_warehouse_prehook(...)` | Same | Same | Same | Correct pattern | PASS |
| Uses `gold_columns()` | `gold_columns('evm', 'blocks')` | `gold_columns('evm', 'transactions')` | `gold_columns('evm', 'events')` | `gold_columns('evm', 'traces')` | Required | PASS |
| Source model | `bronze_sonic_blocks` | `bronze_sonic_transactions` | `bronze_sonic_events` | `bronze_sonic_traces` | Bronze (not Silver) | PASS |

### Gold Transactions -- 24-Column Schema Check

The `gold_columns('evm', 'transactions')` macro generates the following 24 columns (from `macros/config/gold_schema.sql`):

| # | Column | Notes |
|---|--------|-------|
| 1 | `block_number` | Core |
| 2 | `block_timestamp` | Core |
| 3 | `block_date` | Core |
| 4 | `transaction_hash` | Core |
| 5 | `from_address` | Core |
| 6 | `to_address` | Core |
| 7 | `origin_function_signature` | Core |
| 8 | `value` | Core |
| 9 | `tx_fee` | Core |
| 10 | `tx_succeeded` | Core |
| 11 | `gas_used` | Core |
| 12 | `effective_gas_price` | Core |
| 13 | `transaction_index` | Core |
| 14 | `chain` | Core |
| 15 | `artemis_chain_id` | Core |
| 16 | `tx_type` | Extended |
| 17 | `gas_price` | Extended |
| 18 | `max_fee_per_gas` | Extended |
| 19 | `max_priority_fee_per_gas` | Extended |
| 20 | `value_precise_raw` | Extended |
| 21 | `additional_chain_metadata` | VARIANT passthrough |
| 22 | `input_data` | Calldata |
| 23 | `ingested_at` | Operational |
| 24 | `source_row_hash` | Operational |

**Note on `l1_fee`**: Per the `l1_fee_gold_schema_analysis.md` decision (2026-02-19), `l1_fee` was **dropped** as a promoted top-level column. Instead, `additional_chain_metadata` is carried through as a full VARIANT. Downstream consumers can extract `additional_chain_metadata:l1_settlement_data:l1_fee::float` if needed. For Sonic (L1), this path returns NULL as expected since no `l1_settlement_data` domain exists. **This is architecturally correct.**

### Gold `additional_chain_metadata` Passthrough

All 4 Gold models use `gold_columns()` which includes `additional_chain_metadata` as a direct column passthrough from Bronze. Values at Gold:

| Gold Model | `additional_chain_metadata` Value | Status |
|------------|----------------------------------|--------|
| `gold_sonic_blocks` | VARIANT with consensus + blobs + beacon domains | PASS |
| `gold_sonic_transactions` | VARIANT with chain_specific_fees.priority_fee_per_gas | PASS |
| `gold_sonic_events` | NULL (no chain-specific event data) | PASS |
| `gold_sonic_traces` | VARIANT with trace_details domain | PASS |

### Stale Column Check

No stale columns (`has_override`, `override_event_type`, `override_decoded_log`, individual L1 fee columns, individual blob columns) found in any Gold model. All Gold models use the `gold_columns()` macro exclusively.

**Phase 5 Result: PASS**

---

## Phase 6: Schema.yml Validation

### File Existence

| Layer | `schema.yml` exists? | Status |
|-------|---------------------|--------|
| raw/ | YES | PASS |
| bronze/ | YES | PASS |
| silver/ | YES | PASS |
| gold/ | YES | PASS |

All 4 layers have `schema.yml` files with comprehensive column documentation, tests, and descriptions. Additionally, `sonic_sources.yml` exists at the RAW layer.

### `additional_chain_metadata` Documentation

| Layer | Model | Documented in schema.yml? | Description Accurate? | Status |
|-------|-------|--------------------------|----------------------|--------|
| RAW | (not applicable) | N/A | N/A | PASS |
| Bronze blocks | YES | YES -- "consensus, blobs, beacon domains" | Accurate | PASS |
| Bronze transactions | YES | YES -- "chain_specific_fees.priority_fee_per_gas" | Accurate | PASS |
| Bronze events | YES | "NULL for Sonic" | Accurate | PASS |
| Bronze traces | YES | "trace_details domain" | Accurate | PASS |
| Gold blocks | YES | "consensus, blobs, beacon domains" | Accurate | PASS |
| Gold transactions | YES | **"NULL for Sonic (L1 chain, no chain-specific transaction fields)"** | **INACCURATE** | P2 |
| Gold events | YES | "NULL for Sonic" | Accurate | PASS |
| Gold traces | YES | "trace_details domain" | Accurate | PASS |

**P2 (Doc): Gold transactions schema.yml describes `additional_chain_metadata` as "NULL for Sonic"** but Bronze actually packs `chain_specific_fees.priority_fee_per_gas` into it. The VARIANT flows through to Gold via `gold_columns()`. The description should state: "VARIANT containing chain-specific metadata (Sonic: chain_specific_fees.priority_fee_per_gas)".

### Test Definitions

| Layer | Tests | Status |
|-------|-------|--------|
| Bronze blocks | `equal_rowcount` vs RAW, `timestamp_range_match` vs RAW | PASS |
| Bronze transactions | `equal_rowcount` vs RAW, `timestamp_range_match` vs RAW | PASS |
| Bronze events | `equal_rowcount` vs RAW, `timestamp_range_match` vs RAW | PASS |
| Bronze traces | `equal_rowcount` vs RAW, `timestamp_range_match` vs RAW | PASS |
| Gold blocks | `equal_rowcount` vs Bronze | PASS |
| Gold transactions | `equal_rowcount` vs Bronze, `unique`/`not_null` on `transaction_hash` | PASS |
| Gold events | `equal_rowcount` vs Bronze | PASS |
| Gold traces | `equal_rowcount` vs Bronze | PASS |
| Silver (all) | Tests exist but `enabled=false` so they do not execute | PASS |

**Phase 6 Result: PASS (P2 doc issue)**

---

## Phase 7: Project Config + Seeds

### evm_chains_config.sql

**File**: `nextgen_dbt/macros/config/evm_chains_config.sql` (line 45)

```python
{'name': 'sonic', 'model_ref': 'gold_sonic', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']}
```

| Field | Value | Status |
|-------|-------|--------|
| `name` | `'sonic'` | PASS |
| `model_ref` | `'gold_sonic'` | PASS |
| `enabled` | `false` | PASS (new chain, not yet activated) |
| `fact_types` | `['blocks', 'events', 'traces', 'transactions']` | PASS (all 4 types) |

### dbt_project.yml

Sonic section at line 507:
```yaml
sonic:
  +group: sonic
  dune:
    raw:
      +database: RAW
      +schema: SONIC
      +materialized: view
    bronze:
      +database: BRONZE
      +schema: SONIC
      +materialized: incremental
    silver:
      +database: SILVER
      +schema: SONIC
      +materialized: incremental
    gold:
      +database: GOLD
      +schema: SONIC
      +materialized: incremental
```

**Note**: RAW default materialization is `view` in dbt_project.yml, but RAW SQL models override this with `materialized="incremental"` in their config blocks. This is the standard pattern across all Dune chains.

| Check | Status |
|-------|--------|
| Group assignment (`+group: sonic`) | PASS |
| Database/schema mapping per layer | PASS |
| Materialization defaults | PASS |

### chains_seed.csv

**File**: `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` (line 28)

| Field | Value | Expected | Status |
|-------|-------|----------|--------|
| `chain` | `sonic` | `sonic` | PASS |
| `vm_type` | `evm` | `evm` | PASS |
| `chain_id_format` | `eip155` | `eip155` | PASS |
| `chain_id_number` | `146` | `146` | PASS |
| `native_token_symbol` | `S` | `S` | PASS |
| `native_token_decimals` | `18` | `18` | PASS |
| `chain_type` | `layer-1` | `layer-1` | PASS |
| `gas_token_symbol` | `S` | `S` | PASS |
| `gas_token_coingecko_id` | `sonic-3` | `sonic-3` | PASS |
| `settlement_chain_id` | (empty) | L1 has no settlement chain | PASS |
| `is_active` | `TRUE` | Active | PASS |
| `is_testnet` | `FALSE` | Not testnet | PASS |
| `display_name` | `Sonic` | `Sonic` | PASS |
| `block_explorer_url` | `https://sonicscan.org` | Valid | PASS |

### protocol_contracts_seed.csv

Two stablecoin contracts found:

| Protocol | Chain | Contract Address | Type | Symbol | Decimals | Status |
|----------|-------|------------------|------|--------|----------|--------|
| circle | sonic | `0x29219dd400f2bf60e5a23d13be72b486d4038894` | erc20 stablecoin | USDC | 6 | PASS |
| tether | sonic | `0x6047828dc181963ba44974801ff68e538da5eaf9` | erc20 stablecoin | USDT | 6 | PASS |

**Phase 7 Result: PASS**

---

## Phase 8: Cross-Chain Consistency

### Bronze Schema Comparison: Sonic vs Kaia (Dune L1 Reference)

#### Transactions (Most Complex)

| Column | Sonic | Kaia | Notes |
|--------|-------|------|-------|
| Core fields (block_number through tx_succeeded) | IDENTICAL | IDENTICAL | Same column set |
| tx_type normalization | Standard EVM: Legacy/AccessList/DynamicFee/Blob | Kaia-specific: TxTypeLegacyTransaction etc. | Both normalize to EIP-2718 numbers |
| value conversion (hex-to-wei CTE) | `converted_values` CTE | `converted_values` CTE | Same pattern |
| `cumulative_gas_used` window function | YES | YES | Same pattern |
| `additional_chain_metadata` | `chain_specific_fees.priority_fee_per_gas` | `chain_specific_fees.fee_payer + priority_fee_per_gas` | Kaia has fee_payer (delegated fee) |
| `source_row_hash` fields | 14 fields (no fee_payer) | 15 fields (includes fee_payer) | Correct per chain |

**Correct**: Sonic and Kaia differ only where the upstream data differs (Kaia's delegated fee mechanism).

#### Blocks

| Aspect | Sonic | Kaia | Notes |
|--------|-------|------|-------|
| Core block fields (26-column alignment) | YES | YES | Identical |
| `additional_chain_metadata` | consensus + blobs + beacon | consensus only | Sonic has EIP-4844 + beacon |
| Nonce hex conversion | Same pattern | Same pattern | Identical |
| `source_row_hash` fields | Same 5 fields | Same 5 fields | Identical |

**Correct**: Sonic has 3 additional domains in `additional_chain_metadata` (blobs, beacon) due to EIP-4844 support.

#### Events

| Aspect | Sonic | Kaia | Notes |
|--------|-------|------|-------|
| All columns | IDENTICAL | IDENTICAL | 1:1 match |
| `additional_chain_metadata` | `null::variant` | `null::variant` | Both NULL for L1 events |

#### Traces

| Aspect | Sonic | Kaia | Notes |
|--------|-------|------|-------|
| All columns | IDENTICAL | IDENTICAL | 1:1 match |
| `additional_chain_metadata` | `trace_details` domain | `trace_details` domain | Same domain, same fields |

### `additional_chain_metadata` Packing Consistency

Both Sonic and Kaia are L1 chains on Dune. Their `additional_chain_metadata` patterns:

| Fact Type | Sonic | Kaia | Consistent? |
|-----------|-------|------|-------------|
| Blocks | consensus + blobs + beacon | consensus | YES -- Sonic has upstream fields Kaia does not |
| Transactions | chain_specific_fees (priority_fee_per_gas) | chain_specific_fees (fee_payer, priority_fee_per_gas) | YES -- Kaia has delegated fee |
| Events | NULL | NULL | YES |
| Traces | trace_details | trace_details | YES -- identical |

**Phase 8 Result: PASS**

---

## `additional_chain_metadata` Assessment

### Summary Table

| Layer | blocks | transactions | events | traces |
|-------|--------|-------------|--------|--------|
| Bronze | `consensus` + `blobs` + `beacon` | `chain_specific_fees` | NULL | `trace_details` |
| Silver | DEPRECATED | DEPRECATED | DEPRECATED | DEPRECATED |
| Gold | VARIANT passthrough | VARIANT passthrough | NULL passthrough | VARIANT passthrough |

### Why These Domains Are Correct for Sonic (L1)

1. **No `l1_settlement_data`**: Sonic is L1 -- there is no L1 settlement. Correct.
2. **No `l1_to_l2_deposits_data`**: No L1-to-L2 deposits. Correct.
3. **`chain_specific_fees` on transactions**: Dune provides `priority_fee_per_gas` as a separate field (not derivable from other columns). Correct to pack.
4. **`blobs` + `beacon` on blocks**: Sonic supports EIP-4844. Dune source has `blob_gas_used`, `excess_blob_gas`, `parent_beacon_block_root_hex`. Correct to pack.
5. **`trace_details` on traces**: Standard Dune trace metadata (call_type, address, code, refund_address). Same as Kaia. Correct.
6. **NULL on events**: No chain-specific event fields from Dune. Correct.

---

## Silver Layer Status and Justification

All 4 Silver models are `enabled=false` (deprecated). This is correct for the Dune provider because:

1. **Events**: Dune provides `TX_FROM_HEX` and `TX_TO_HEX` directly in logs. No Silver JOIN to transactions needed for address enrichment (unlike Goldsky).
2. **Traces**: Dune provides `TX_FROM_HEX` and `TX_TO_HEX` directly in traces. Same reason.
3. **Transactions/Blocks**: Silver provided no additional transformation beyond Bronze. Pass-through eliminated.

Gold models reference Bronze directly, reducing pipeline complexity by 1 hop.

---

## Issues Found

| Sev | Issue | Location | Status |
|-----|-------|----------|--------|
| P2 (Doc) | Gold transactions schema.yml describes `additional_chain_metadata` as "NULL for Sonic" but Bronze actually packs `chain_specific_fees.priority_fee_per_gas` into it. The VARIANT flows through to Gold. | `gold/schema.yml` line 177 | Open |
| P2 (Doc) | Silver schema.yml has extensive phantom column documentation for disabled models. Silver blocks lists ~30+ columns (network, builder_name, blob_gas_used, etc.), Silver transactions lists blob/auth/signature phantom columns. All cosmetic since models are disabled. | `silver/schema.yml` | Open (cosmetic) |

---

## Notes

1. **Source database**: Uses `zksync_dune` database (same as Kaia reference chain). This is the shared Dune database for all chains.
2. **Warehouse naming**: Correctly uses `NEXTGEN_SONIC_SMALL` / `NEXTGEN_SONIC_XL` pattern throughout all layers.
3. **Chain-specific handling**: Sonic's 4 extra block columns (blob/beacon) are properly packed into `additional_chain_metadata` variant column. Kaia's `fee_payer` columns are correctly omitted.
4. **Nonce conversion**: Bronze blocks includes a detailed hex-to-number conversion for `NONCE_HEX` using the `repeat('X', length)` format pattern, with proper NULL handling. Same pattern as Kaia.
5. **Value conversion**: Bronze transactions uses a `converted_values` CTE for hex-to-wei conversion with the same pattern as Kaia. Includes detailed bug-fix comments explaining why `try_to_number(hex, 16)` was wrong.
6. **Timezone conversion**: All Bronze models properly apply `CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', ...)` for block timestamps.
7. **`chain_assignment` CTE**: All Bronze models correctly use `where chain = 'sonic' and is_current = true` filter.
8. **`gold_columns()` macro**: All Gold models use the centralized macro for schema enforcement. Schema changes propagate automatically to all 22 chains.
9. **EIP-4844 support**: Sonic is one of the few chains with blob fields in its Dune source (also Ethereum, Monad). These are correctly packed into the `blobs` domain.
10. **`normalize_numeric_for_hash`**: Bronze transactions uses this macro for FLOAT columns in the row hash to prevent spurious hash changes from floating-point precision issues.

---

## Final Status: PASS

All 21 model and configuration files are correctly structured, follow the medallion architecture conventions, match the Kaia reference pattern with appropriate Sonic-specific differences, and are properly registered in project configuration. Two P2 documentation issues identified (Gold transactions schema.yml description, Silver phantom columns) -- both cosmetic with no runtime impact.
