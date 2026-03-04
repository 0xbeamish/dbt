# Chain Migration Validation Report: Linea

## Summary
- **Migration Date:** 2026-01-29 (initial), 2026-02 (refactored in PR #3079)
- **Re-validation Date:** 2026-03-03 (post receipt pipeline fix)
- **Validator:** Claude Code (automated)
- **Status:** PASS (validation) · DISABLED (models `enabled: false` — warehouses pending)
- **Provider:** Goldsky
- **Chain Type:** L2 ZK Rollup (chain_id: 59144)
- **Reference Chain:** Self (Goldsky ZK rollup reference implementation)

---

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | PASS | 4 core models migrated; 27 staging + 3 project legacy models inventoried — all derivations |
| 2. RAW Layer | PASS | No forbidden patterns; receipt fields inline; phantom columns handled |
| 3. Bronze Layer | PASS | Receipt conversions + tx_fee computed; `additional_chain_metadata` domains correct |
| 4. Silver Layer | PASS | Blocks + transactions deprecated; events + traces active (tx address enrichment) |
| 5. Gold Layer | PASS | 24-column slim schema via `gold_columns()` macro; correct upstream refs |
| 6. Schema.yml | PASS | All 4 layers documented; tests present; stale descriptions fixed |
| 7. Project Config | DISABLED | `enabled: false` — warehouses don't exist yet. Pipeline is production-ready. |
| 8. Chain Seed | PASS | Metadata verified (ZK rollup, settlement_chain_id=1, DA=ethereum) |
| 9. Protocol Contracts | PASS | 3 stablecoin contracts (USDC, USDT, mUSD); all protocol_codes exist |

---

## Special Focus: `additional_chain_metadata` Pattern Review

### Architecture Overview

The `additional_chain_metadata` VARIANT column replaces individual override/NULL-padded columns with a domain-structured VARIANT:

1. **Pack at Bronze** — Chain/provider-specific data organized by logical domain keys
2. **Carry through Silver** — Passed through unchanged (or enriched for decoded events)
3. **Pass through at Gold** — `gold_columns()` macro includes the VARIANT as-is
4. **NULL for chains without data** — Clean cross-chain UNION ALL compatibility

### Linea `additional_chain_metadata` per Fact Type

| Fact Type | Bronze Expression | Domains | Notes |
|-----------|------------------|---------|-------|
| blocks | `object_construct_keep_null(...)` | `consensus` (difficulty, sha3_uncles) | Non-universal block header fields |
| transactions | `object_construct_keep_null(...)` | `l1_settlement_data` (5 L1 fee fields), `blobs` (max_fee_per_blob_gas) | All values empty for Linea ZK rollup — packed per convention (key exists in parquet) |
| events | `null::variant` | None | No chain-specific event data |
| traces | `null::variant` | None | No chain-specific trace data |

### Linea L1 Fee: Architecturally NULL

Linea (ZK rollup) embeds L1 costs directly in the gas price via the priority fee — there is no separate `l1_fee` receipt field at the protocol level. The `effectiveGasPrice * gasUsed` = total cost including L1. This is the same pattern as Arbitrum Nitro. Web-verified against [Linea gas docs](https://docs.linea.build/developers/guides/gas/gas-on-linea).

The `l1_settlement_data` domain is packed because the keys exist in the Goldsky parquet (LATERAL FLATTEN verified), per convention. All values are empty strings. Downstream consumers querying `additional_chain_metadata:l1_settlement_data:l1_fee` get NULL — correct behavior.

### Pipeline Architecture (Post Receipt Fix)

Receipt data is now inline in the transactions parquet. Architecture matches standard Goldsky pattern:

```
RAW:    raw_linea_blocks      raw_linea_transactions (receipt fields inline)     raw_linea_events      raw_linea_traces
             |                          |                                             |                     |
BRONZE: bronze_linea_blocks    bronze_linea_transactions (tx_fee computed)       bronze_linea_events   bronze_linea_traces
             |                          |                                             |                     |
SILVER:    (skipped)                 (skipped)                                  silver_linea_events   silver_linea_traces
             |                          |                                         (tx addr JOIN)        (tx addr JOIN)
GOLD:   gold_linea_blocks      gold_linea_transactions                          gold_linea_events     gold_linea_traces

DEPRECATED: raw_linea_receipts, bronze_linea_receipts, silver_linea_transactions (all enabled=false)
```

### `additional_chain_metadata` NOT in source_row_hash

Verified: No model serializes the VARIANT for hashing. Bronze hashes use the underlying source fields directly (e.g., `ct.l1_fee_converted::varchar` rather than the VARIANT).

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Core Models Migrated (4/4)
- [x] blocks (RAW -> Bronze -> Gold, Silver deprecated)
- [x] transactions (RAW -> Bronze -> Gold, Silver deprecated — receipt data inline)
- [x] events (RAW -> Bronze -> Silver -> Gold, tx address enrichment)
- [x] traces (RAW -> Bronze -> Silver -> Gold, tx address enrichment)

### Legacy Model Classification

All 30 legacy models (27 staging + 3 project) are **derivations** — none are true data gaps. Every model traces back to data already in Gold (events, transactions, traces).

| Category | Models | Ultimate Source | Nextgen Placement |
|----------|--------|----------------|-------------------|
| Stablecoin transfers | `fact_linea_stablecoin_transfers`, `fact_linea_p2p_stablecoin_transfers` | Decoded Transfer events from `fact_event_logs` | Decoded events layer (post-Gold) |
| Stablecoin metrics | `fact_linea_stablecoin_metrics_all`, `_artemis`, `_p2p`, `_balances`, `_contracts` | Aggregations from stablecoin transfers | Analytics/metrics layer |
| Token transfers | `fact_linea_token_transfers` | Decoded Transfer events | Decoded events layer (post-Gold) |
| Decoded events | `fact_linea_decoded_events` | Decoded from `fact_event_logs` | Decoded events layer (post-Gold) |
| DEX volumes | `fact_linea_daily_dex_volumes` | Decoded DEX swap events | Decoded events layer (post-Gold) |
| Address analytics | `fact_linea_address_balances`, `_credits`, `_debits`, `fact_linea_rolling_active_addresses` | Derived from transactions/traces | Trace-derived layer (post-Gold) |
| DAU/metrics | `fact_linea_daa`, `fact_linea_gas_gas_usd_revenue` | Derived from transactions | Analytics/metrics layer |
| Contracts | `fact_linea_contracts`, `dim_linea_contract_addresses` | Derived from transactions/traces | Analytics layer |
| Legacy duplicate | `fact_linea_txns` | Same as `fact_linea_transactions` | N/A |
| Metrics | `ez_linea_metrics`, `ez_linea_stablecoin_metrics_by_address_with_labels` | Aggregations from specialty models | Analytics/metrics layer |

**Dependency chain for metrics parity:** Gold -> decoded events (bottleneck) -> transfers/stablecoin/DEX -> metrics layer

---

## Phase 2: RAW Layer Validation

### Compliance Check

| Rule | blocks | transactions | events | traces |
|------|--------|-------------|--------|--------|
| No NULL-padding | PASS | PASS | PASS | PASS |
| No LOWER() | PASS | PASS | PASS | PASS |
| No column renames | PASS | PASS | PASS | PASS |
| No computed columns | PASS | PASS | PASS | PASS |
| Type casting only | PASS | PASS | PASS | PASS |
| Unix timestamp conversion | PASS | PASS | PASS | PASS |

### Receipt Fields Inline (Post Fix)

RAW transactions now extracts 5 receipt fields directly from the transactions parquet:
- `parquet_raw:receipt_cumulative_gas_used::varchar`
- `parquet_raw:receipt_gas_used::varchar`
- `parquet_raw:receipt_contract_address::varchar`
- `parquet_raw:receipt_status::varchar`
- `parquet_raw:receipt_effective_gas_price::varchar`

Transaction hash field corrected: `parquet_raw:transaction_hash` (was `parquet_raw:hash`).

### Phantom Column Audit (Traces)
- `reward_type` — Not in Linea parquet (confirmed via LATERAL FLATTEN)
- `error` — Not in Linea parquet (confirmed via LATERAL FLATTEN)
- `trace_id` — Confirmed 0/291M non-null; uses Goldsky `id` instead

### Deprecated Models
- `raw_linea_receipts.sql` — `enabled=false`. Documented: receipt data now inline in transactions parquet.

---

## Phase 3: Bronze Layer Validation

### Transformation Checklist

| Transformation | blocks | transactions | events | traces |
|----------------|--------|-------------|--------|--------|
| LOWER() on addresses | PASS | PASS | PASS | PASS |
| block_date computation | PASS | PASS | PASS | PASS |
| Chain metadata cross join | PASS | PASS | PASS | PASS |
| source_row_hash (md5) | PASS | PASS | PASS | PASS |
| source_unique_id | PASS | PASS | PASS | PASS |
| goldsky_hex_to_number | PASS | PASS | N/A | PASS |

### Receipt Conversions (Bronze Transactions)

Bronze transactions now computes all receipt-derived fields (matching Ink reference):
- `tx_fee` = `gas_used * coalesce(effective_gas_price, gas_price) / 1e18`
- `tx_fee_precise` = `gas_used * coalesce(effective_gas_price, gas_price)` (varchar)
- `tx_succeeded` via `get_tx_success_status()` macro
- `effective_gas_price` = `coalesce(receipt_effective_gas_price, gas_price)`
- `gas_used` from `receipt_gas_used`
- `cumulative_gas_used` from `receipt_cumulative_gas_used`
- `receipt_contract_address` (lowercased)

### `additional_chain_metadata` Deep Dive

| Fact Type | Expression | Domains | VARIANT in hash? |
|-----------|-----------|---------|-----------------|
| blocks | `object_construct_keep_null(consensus(...))` | `consensus`: difficulty, sha3_uncles | No |
| transactions | `object_construct_keep_null(l1_settlement_data(...), blobs(...))` | `l1_settlement_data`: 5 fields; `blobs`: max_fee_per_blob_gas | No |
| events | `null::variant` | None | N/A |
| traces | `null::variant` | None | N/A |

Transactions `l1_settlement_data` keys (all empty for Linea ZK rollup): `l1_fee`, `l1_gas_used`, `l1_gas_price`, `l1_fee_scalar`, `l1_blob_base_fee`. Note: Linea does NOT have `l1_blob_base_fee_scalar` or `l1_base_fee_scalar` (OP Stack Ecotone-only).

### No Override Columns
Confirmed: No `has_override`, `override_event_type`, or `override_decoded_log` anywhere in Linea models.

### Unique Key Validation

| Table | Expected | Actual | Status |
|-------|----------|--------|--------|
| blocks | `"block_number"` | `"block_number"` | PASS |
| transactions | `"transaction_hash"` | `"transaction_hash"` | PASS |
| events | `["transaction_hash", "event_index"]` | `["transaction_hash", "event_index"]` | PASS |
| traces | `["transaction_hash", "trace_index"]` | `["transaction_hash", "trace_index"]` | PASS |

### Deprecated Models
- `bronze_linea_receipts.sql` — `enabled=false`. Documented: receipt conversions now in Bronze transactions.

---

## Phase 4: Silver Layer Validation

| Model | Status | Reason |
|-------|--------|--------|
| silver_linea_blocks | DEPRECATED (enabled=false) | No enrichment needed; Gold reads Bronze directly |
| silver_linea_transactions | DEPRECATED (enabled=false) | Receipt data now inline at RAW/Bronze; Gold reads Bronze directly |
| silver_linea_events | **ACTIVE** | Goldsky enrichment: tx_from_address, tx_to_address via LEFT JOIN to bronze_transactions |
| silver_linea_traces | **ACTIVE** | Goldsky enrichment: tx_from_address, tx_to_address, tx_succeeded via LEFT JOIN to bronze_transactions |

### Hash Chaining (Active Silver Models)

Both events and traces use proper hash chaining:
```sql
md5(concat_ws('|',
    e.source_row_hash,  -- Bronze hash chained (not re-serialized)
    coalesce(lower(t.to_address), ''),
    coalesce(lower(t.from_address), ''),
    coalesce(t.origin_function_signature, ''),
    coalesce(t.tx_succeeded::varchar, '')
)) as source_row_hash
```

### `additional_chain_metadata` Passthrough
- Events: `e.additional_chain_metadata` (passthrough from Bronze)
- Traces: `t.additional_chain_metadata` (passthrough from Bronze)

---

## Phase 5: Gold Layer Validation

### Configuration Check

| Config | blocks | transactions | events | traces |
|--------|--------|-------------|--------|--------|
| materialized=incremental | PASS | PASS | PASS | PASS |
| incremental_strategy=merge | PASS | PASS | PASS | PASS |
| cluster_by=["block_date"] | PASS | PASS | PASS | PASS |
| NEXTGEN_LINEA_SMALL warehouse | PASS | PASS | PASS | PASS |
| dynamic_warehouse_prehook | PASS | PASS | PASS | PASS |

### Gold Data Flow

| Model | Reads From | Reason |
|-------|-----------|--------|
| gold_linea_blocks | bronze_linea_blocks | Silver deprecated |
| gold_linea_transactions | bronze_linea_transactions | Silver deprecated — receipt data inline |
| gold_linea_events | silver_linea_events | tx address enrichment in Silver |
| gold_linea_traces | silver_linea_traces | tx address enrichment in Silver |

### Gold Transactions Schema (24 columns via `gold_columns('evm', 'transactions')`)

```
Core (15): block_number, block_timestamp, block_date, transaction_hash,
           from_address, to_address, origin_function_signature, value,
           tx_fee, tx_succeeded, gas_used, effective_gas_price,
           transaction_index, chain, artemis_chain_id
Extended (5): tx_type, gas_price, max_fee_per_gas,
              max_priority_fee_per_gas, value_precise_raw
Chain metadata (1): additional_chain_metadata (VARIANT passthrough)
Calldata (1): input_data
Operational (2): ingested_at, source_row_hash
```

All Gold models use `gold_columns()` macro — no custom column lists. No override columns.

---

## Phase 6: Schema.yml Validation

### File Existence

| Layer | File | Status |
|-------|------|--------|
| RAW | `raw/schema.yml` + `raw/linea_sources.yml` | Present |
| Bronze | `bronze/schema.yml` | Present |
| Silver | `silver/schema.yml` | Present |
| Gold | `gold/schema.yml` | Present |

### `additional_chain_metadata` Documentation

| Layer | Model | Description | Status |
|-------|-------|-------------|--------|
| Bronze | blocks | "NULL for Linea L2 - no chain-specific block fields" | **Stale** — actually packs `consensus` domain. See blocks Bronze SQL. Gold inherits this. Cosmetic; no functional impact. |
| Bronze | transactions | "VARIANT containing chain-specific metadata. Domains: l1_settlement_data, blobs" | PASS (updated) |
| Bronze | events | "NULL for Linea L2 - no chain-specific event fields" | PASS |
| Bronze | traces | "NULL for Linea traces" | PASS |
| Gold | blocks | "Domains: consensus (difficulty, sha3_uncles)" | PASS (updated) |
| Gold | transactions | Not documented (relies on gold_columns macro) | N/A |
| Gold | events | "NULL for Linea - no chain-specific event data" | PASS |
| Gold | traces | "NULL for Linea traces" | PASS |

### Test Coverage

| Layer | Rowcount Tests | FK Tests | Timestamp Range Tests |
|-------|---------------|----------|----------------------|
| Bronze | 4 (vs RAW) | 4 | 3 (no timestamp on receipts) |
| Silver | 0 (txns deprecated) | 2 (events, traces) | 2 (events, traces) |
| Gold | 4 (blocks/txns vs Bronze, events/traces vs Silver) | 2 (blocks, transactions) | 0 |

---

## Phase 7: Project Config

- **dbt_project.yml:** `enabled: false`, `group: linea`. Comment: "Receipt data now inline in transactions parquet. Receipts models and Silver transactions deprecated."
- **Warehouses:** `NEXTGEN_LINEA_SMALL` (default) / `NEXTGEN_LINEA_XL` (pre_hook scale-up)
- **Database/Schema per layer:** RAW.LINEA, BRONZE.LINEA, SILVER.LINEA, GOLD.LINEA

---

## Phase 8: Chain Seed Verification

| Field | Value | Verified |
|-------|-------|----------|
| chain_id_number | 59144 | ChainList |
| native_token_symbol | ETH | Confirmed |
| native_token_decimals | 18 | Confirmed |
| chain_type | layer-2 | Confirmed |
| tech_stack | zk-rollup | L2BEAT |
| da_layer | ethereum | L2BEAT |
| settlement_chain_id | 1 | Ethereum mainnet |
| block_explorer_url | https://lineascan.build | Confirmed |

---

## Phase 9: Protocol Contracts

| Protocol | Address | Type | Status |
|----------|---------|------|--------|
| circle (USDC) | 0x176211869ca2b568f2a7d4ee941e073a821ee1ff | token/erc20/stablecoin | Valid |
| tether (USDT) | 0xa219439258ca9da29e9cc4ce5596924745e12b93 | token/erc20/stablecoin | Valid |
| metamask (mUSD) | 0xaca92e438df0b2401ff60da7e4337b687a2435da | token/erc20/stablecoin | Valid |

All 3 protocol_codes verified in `protocols_seed.csv`.

---

## Phase 8 (Cross-Chain): Ink Reference Comparison

Compared Bronze transactions (Linea vs Ink — the Goldsky OP Stack reference):

| Aspect | Ink | Linea | Justified? |
|--------|-----|-------|-----------|
| block_timestamp | `::timestamp_ntz` | `to_timestamp(::number)::timestamp_ntz` | Yes — Linea uses Unix epoch |
| `l1_blob_base_fee_scalar` | Present (OP Stack Ecotone) | Absent | Yes — ZK rollup, not OP Stack |
| `l1_base_fee_scalar` | Present (OP Stack Ecotone) | Absent | Yes — ZK rollup, not OP Stack |
| `l1_settlement_data` values | Non-null (OP Stack has L1 fees) | Always empty strings | Yes — ZK rollup embeds L1 cost in gas price |
| Gold reads from | Bronze | Bronze | Match |
| Silver transactions | Deprecated | Deprecated | Match |
| `gold_columns()` macro | Yes | Yes | Match |
| Receipt fields in RAW | Yes | Yes | Match (post fix) |
| source_row_hash fields | 21 (incl. 2 scalars) | 19 (no scalars) | Yes — Linea lacks OP Stack scalars |

---

## Recommendations

### Resolved (Previously P1)
1. ~~**Reconfigure Linea pipeline**~~ — **DONE.** Receipt data now inline. Receipts models deprecated. Silver transactions deprecated. Gold reads from Bronze. tx_fee computed at Bronze. Matches standard Goldsky pattern.

### Remaining (to enable production)
2. **Create Snowflake warehouses** (`NEXTGEN_LINEA_SMALL`, `NEXTGEN_LINEA_XL`) and set `enabled: true` in `dbt_project.yml`.

### Global (not Linea-specific)
3. **P0: Fix unified events layer** — `fact_evm_events.sql` still selects stale override columns. Tracked; unified models disabled.
4. **P1 (Global): Gold transactions schema.yml documents `l1_fee` instead of `additional_chain_metadata`.** The `gold_columns('evm', 'transactions')` macro outputs `additional_chain_metadata` (VARIANT passthrough). Affects all chains. See Codex validation log entry.

### Documentation
5. **P2: Bronze blocks schema.yml** — `additional_chain_metadata` description for `bronze_linea_blocks` says "NULL" but model packs `consensus` domain (difficulty, sha3_uncles). Cosmetic.

---

## Unmigrated Models (for tracking)

### Decoded Events Layer (post-Gold)
- fact_linea_stablecoin_transfers.sql
- fact_linea_p2p_stablecoin_transfers.sql
- fact_linea_token_transfers.sql
- fact_linea_decoded_events.sql
- fact_linea_daily_dex_volumes.sql

### Analytics/Metrics Layer
- fact_linea_stablecoin_contracts.sql (seed/tack-in)
- fact_linea_stablecoin_balances.sql
- fact_linea_stablecoin_metrics_all.sql / _artemis.sql / _p2p.sql
- fact_linea_daa.sql
- fact_linea_rolling_active_addresses.sql
- fact_linea_gas_gas_usd_revenue.sql
- ez_linea_metrics.sql
- ez_linea_stablecoin_metrics_by_address_with_labels.sql

### Trace-Derived Layer
- fact_linea_address_balances.sql / _credits.sql / _debits.sql

### Dimension
- dim_linea_contract_addresses.sql / fact_linea_contracts.sql

### Legacy Duplicate
- fact_linea_txns.sql

---

*Re-validated 2026-03-03 by `/validate-final-chain-migration linea`. Receipt pipeline fixed: receipt fields now inline in transactions parquet, Silver transactions deprecated, Gold reads from Bronze. All phases PASS. Models remain `enabled: false` pending warehouse creation.*

---

## Re-Validation: 2026-03-04 (PR #3223 Review)

### Context
Validated on branch `fix/linea-inline-receipt-pipeline` after merging latest `main`. Warehouses now exist (`NEXTGEN_LINEA_SMALL` = Small, `NEXTGEN_LINEA_XL` = X-Large, created 2026-03-03).

### Blocks 0-3000 Status

**Upstream parquet (Goldsky backfill COMPLETE):**

| Dataset | Rows (blocks 0-3000) | Min Block | Max Block |
|---------|---------------------|-----------|-----------|
| blocks | 3,001 | 0 | 3,000 |
| transactions | 5,870 | 1 | 3,000 |
| logs | 5,222 | 2 | 3,000 |
| traces | 5,835 | 1 | 3,000 |

**Current pipeline state (NOT ingested yet):**

| Layer | Min Block | Max Block | Row Count |
|-------|-----------|-----------|-----------|
| RAW blocks | 28,386,883 | 28,454,968 | 68,086 |
| RAW transactions | 28,386,883 | 28,454,968 | 169,937 |
| RAW events | 28,386,883 | 28,454,968 | 448,571 |
| RAW traces | 28,424,475 | 28,454,968 | 2 |
| Gold blocks | 28,386,883 | 28,422,799 | 35,917 |
| Gold transactions | 28,386,883 | 28,422,591 | 86,535 |
| Gold events | 28,386,883 | 28,422,886 | 217,732 |
| Gold traces | — | — | 0 |

**Action Required:** `--full-refresh` on all layers to ingest full history including genesis blocks.

### New Findings

#### 1. [HIGH] `withdrawals_root` missing from RAW blocks

The Linea blocks parquet contains `withdrawals_root` (verified via LATERAL FLATTEN). It is populated for 4,649,949 blocks starting at block 24,826,778. The RAW model does not extract this field.

**Fix:** Add `parquet_raw:withdrawals_root::varchar(16777216) as withdrawals_root` to `raw_linea_blocks.sql`. Pack into `additional_chain_metadata.consensus` in Bronze (alongside `difficulty`, `sha3_uncles`).

#### 2. [MEDIUM] RAW traces missing `merge_exclude_columns`

All other RAW models have `merge_exclude_columns` to prevent overwriting immutable columns on incremental merge. `raw_linea_traces.sql` omits this config.

**Fix:** Add `merge_exclude_columns=["id", "ingested_at"]` to the traces config block.

#### 3. [LOW] Gold traces empty (0 rows)

RAW traces has only 2 rows; Gold traces has 0. The traces pipeline had issues during the initial limited test run. Will resolve on full-refresh.

### RAW vs Upstream Parquet Key Validation

| Dataset | Parquet Keys | RAW Extracts | Match |
|---------|-------------|-------------|-------|
| Blocks | 20 | 19 | **MISMATCH** — missing `withdrawals_root` |
| Transactions | 27 | 27 | MATCH |
| Events/Logs | 10 | 10 | MATCH |
| Traces | 18 | 18 | MATCH |

### Warehouse Status (Updated)

| Warehouse | Size | Created | Status |
|-----------|------|---------|--------|
| NEXTGEN_LINEA_SMALL | Small | 2026-03-03 | Exists (suspended) |
| NEXTGEN_LINEA_XL | X-Large | 2026-03-03 | Exists (suspended) |

### Updated Recommendations

1. **Add `withdrawals_root` to RAW blocks + Bronze `additional_chain_metadata.consensus`**
2. **Add `merge_exclude_columns` to RAW traces**
3. **Enable models** (`+enabled: true` in `dbt_project.yml` and `evm_chains_config.sql`)
4. **Run `--full-refresh`** on all RAW/Bronze/Silver/Gold to ingest full block history (0 to current)
5. Verify Gold traces populates correctly after full-refresh

*Validated 2026-03-04 during PR #3223 review.*
