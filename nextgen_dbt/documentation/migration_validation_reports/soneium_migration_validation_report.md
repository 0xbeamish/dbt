# Chain Migration Validation Report: Soneium

## Summary
- **Initial Validation Date:** 2026-01-29
- **God PR Re-validation Date:** 2026-02-18
- **Validator:** Claude Code (automated)
- **PR:** #3079 (`akhil/nextgen-god-branch`)
- **Status:** PASS
- **Reference Chain:** Ink (Goldsky OP Stack)

## Chain Context

| Attribute | Value |
|-----------|-------|
| Provider | Goldsky |
| Chain Type | L2 (OP Stack) |
| Chain ID | 1868 |
| Native Token | ETH |
| Settlement | Ethereum mainnet (chain_id=1) |
| DA Layer | ethereum |
| Fact Types | events, transactions |
| Blocks/Traces | Not available from Goldsky |

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | PASS | 10 legacy models — all derivations, no true data gaps |
| 2. RAW Layer | PASS | No forbidden patterns; column set matches Ink reference exactly |
| 3. Bronze Layer | PASS | `additional_chain_metadata` correctly packs `l1_settlement_data` + `blobs` domains |
| 4. Silver Layer | PASS | Events ACTIVE (tx addr enrichment); Transactions DEPRECATED |
| 5. Gold Layer | PASS | 24-column slim transactions; `l1_fee` correctly unpacked |
| 6. Schema.yml | PASS | All 4 layers documented; `additional_chain_metadata` described |
| 7. Project Config + Seeds | PASS | `enabled: true`, correct `fact_types`, chain seed verified |
| 8. Cross-Chain Consistency | PASS | 1:1 structural match with Ink reference |

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Legacy Model Inventory

**`models/staging/soneium/` (9 SQL files):**

| Model | Ultimate Source | Classification | Nextgen Placement |
|-------|---------------|----------------|-------------------|
| `fact_soneium_events.sql` | `clean_goldsky_events_v2` macro → Goldsky logs parquet | **Derivation** — data IS in Gold events | Core pipeline (migrated) |
| `fact_soneium_transactions.sql` | Goldsky transactions parquet directly | **Derivation** — data IS in Gold transactions | Core pipeline (migrated) |
| `fact_soneium_decoded_events.sql` | `decode_artemis_events` macro → events | **Derivation** — decoded events layer | Post-Gold decoded events layer |
| `fact_soneium_bridge_transfers.sql` | Decoded L1 events + bridge complete transfers | **Derivation** — bridge layer | Post-Gold bridge pipeline |
| `fact_soneium_bridge_complete_transfers.sql` | `combine_l1_l2_transfers` → L1+L2 bridge | **Derivation** — bridge layer | Post-Gold bridge pipeline |
| `fact_soneium_l1_bridge_transfers.sql` | `get_superchain_l1_native_bridges` → Ethereum L1 | **Cross-chain** — Ethereum observation | Cross-chain pipeline |
| `fact_soneium_l2_bridge_transfers.sql` | `get_superchain_l2_native_bridges_goldsky` → Soneium events | **Derivation** — decoded events | Post-Gold decoded events layer |
| `fact_soneium_bridge_flows.sql` | Aggregation of `fact_soneium_bridge_complete_transfers` | **Derivation** — analytics | Analytics/metrics layer |
| `fact_soneium_fundamental_metrics.sql` | `get_goldsky_chain_fundamental_metrics` → events + txns | **Derivation** — metrics | Analytics/metrics layer |

**`models/projects/soneium/core/` (1 SQL file):**

| Model | Ultimate Source | Classification | Nextgen Placement |
|-------|---------------|----------------|-------------------|
| `ez_soneium_metrics.sql` | Refs `fact_soneium_fundamental_metrics` + price data | **Derivation** — metrics | Analytics/metrics layer |

### Assessment

**No true data gaps.** All 10 legacy models are derivations of data already in Gold (events, transactions) or cross-chain observations (Ethereum L1 bridge data). No genesis tack-ins, no pre-provider data stitching needed.

**Dependency chain for metrics parity:**
```
Gold events/txns → decoded events (bottleneck) → bridge/transfers → metrics layer
```

The bottleneck is the decoded events layer, not the core pipeline.

---

## Phase 2: RAW Layer Validation

### Forbidden Pattern Scan

| Pattern | Result |
|---------|--------|
| `null::` (NULL-padding) | PASS — no matches |
| `lower(` (address normalization) | PASS — only in comments |
| `::date as`, `* 1e9`, `md5(`, `concat_ws` (computed) | PASS — no matches |

### RAW Column Comparison: Soneium vs Ink (Reference)

**Transactions:** Identical column set. Both extract the same 28 parquet fields + 2 audit timestamps.

**Events:** Identical column set. Both extract the same 10 parquet fields + 2 audit timestamps.

### Legacy Phantom Columns

The legacy `fact_soneium_transactions.sql` extracts 6 additional columns not in nextgen RAW:
- `receipt_root_hash` — rarely populated, not needed for analytics
- `blob_versioned_hashes` — string blob hashes, not used in fee computation
- `receipt_l1_block_number` — L1 block reference, could be added to `l1_settlement_data` domain if needed
- `gateway_fee`, `fee_currency`, `gateway_fee_recipient` — Celo L1-specific fields, phantom on Soneium (always NULL)

**None of these are in the Ink reference either.** These are either phantom fields from the generic Goldsky template or niche fields not required for the standardized schema.

---

## Phase 3: Bronze Layer Validation

### Standard Transformation Checklist

| Transformation | Transactions | Events |
|----------------|-------------|--------|
| LOWER() on addresses | `from_address`, `to_address`, `transaction_hash`, `receipt_contract_address` | `transaction_hash`, `contract_address` |
| block_date computation | `block_timestamp::date` | `block_timestamp::date` |
| Chain metadata cross join | `gold_chains_metadata` | `gold_chains_metadata` |
| source_row_hash (md5) | `md5(concat_ws(...))` — 21 fields | `md5(concat_ws(...))` — 6 fields |
| source_unique_id | `ct.id` | `re.id` |

### `additional_chain_metadata` Assessment

**Transactions:**
```sql
object_construct_keep_null(
    'l1_settlement_data', object_construct_keep_null(
        'l1_fee', 'l1_gas_used', 'l1_gas_price', 'l1_fee_scalar',
        'l1_blob_base_fee', 'l1_blob_base_fee_scalar', 'l1_base_fee_scalar'
    ),
    'blobs', object_construct_keep_null(
        'max_fee_per_blob_gas'
    )
)
```

- **Domains:** `l1_settlement_data` (7 fields) + `blobs` (1 field)
- **All available L1 fee fields included:** PASS
- **Not in source_row_hash:** PASS — hash uses underlying converted fields directly
- **Matches Ink reference:** PASS — identical domain structure

**Events:**
- `null::variant` — Correct (no chain-specific event fields)

### Stale Override Columns

No `has_override`, `override_event_type`, or `override_decoded_log` found anywhere in the chain's models. PASS.

### Unique Keys

| Table | Expected | Actual | Status |
|-------|----------|--------|--------|
| transactions | `"transaction_hash"` | `"transaction_hash"` | PASS |
| events | `["transaction_hash", "event_index"]` | `["transaction_hash", "event_index"]` | PASS |

---

## Phase 4: Silver Layer Validation

### Silver Status

| Model | Status | Justification |
|-------|--------|---------------|
| silver_soneium_transactions | `enabled=false` (deprecated) | No enrichment needed; Gold reads Bronze directly |
| silver_soneium_events | **ACTIVE** | Goldsky doesn't provide `tx_from_address`/`tx_to_address` in logs; requires LEFT JOIN to `bronze_soneium_transactions` |

### Silver Events — `additional_chain_metadata` Passthrough

`e.additional_chain_metadata` — passthrough from Bronze. PASS.

### Silver Events — Hash Chaining

```sql
md5(concat_ws('|',
    e.source_row_hash,  -- Bronze hash chained
    coalesce(lower(t.to_address), ''),
    coalesce(lower(t.from_address), ''),
    coalesce(t.origin_function_signature, ''),
    coalesce(t.tx_succeeded::varchar, '')
))
```

Correctly chains from Bronze hash and adds enriched fields. PASS.

---

## Phase 5: Gold Layer Validation

### Configuration Check

| Config | Transactions | Events |
|--------|-------------|--------|
| materialized | incremental | incremental |
| incremental_strategy | merge | merge |
| cluster_by | `["block_date"]` | `["block_date"]` |
| snowflake_warehouse | `NEXTGEN_SONEIUM_SMALL` | `NEXTGEN_SONEIUM_SMALL` |
| pre_hook | `dynamic_warehouse_prehook(SMALL, XL)` | `dynamic_warehouse_prehook(SMALL, XL)` |
| Reads from | Bronze (skip Silver) | Silver (enrichment needed) |

### Gold Transactions — 24-Column Schema

```
 1. block_number              13. transaction_index
 2. block_timestamp            14. chain
 3. block_date                 15. artemis_chain_id
 4. transaction_hash           16. tx_type
 5. from_address               17. gas_price
 6. to_address                 18. max_fee_per_gas
 7. origin_function_signature  19. max_priority_fee_per_gas
 8. value                      20. value_precise_raw
 9. tx_fee                     21. l1_fee (unpacked from additional_chain_metadata)
10. tx_succeeded               22. input_data
11. gas_used                   23. ingested_at
12. effective_gas_price        24. source_row_hash
```

**Exactly 24 columns.** Matches Ink reference identically. PASS.

### Gold Transactions — `l1_fee` Extraction

```sql
additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee
```

PASS.

### Gold Events — `additional_chain_metadata` Passthrough

`additional_chain_metadata` passed through from Silver as-is (NULL for Soneium). PASS.

### No Stale Columns

No `has_override`, `override_event_type`, `override_decoded_log`, or separate `builder_entity`/`builder_category` in Gold. PASS.

---

## Phase 6: Schema.yml Validation

### File Existence

| Layer | File | Status |
|-------|------|--------|
| RAW | `raw/schema.yml` | Present |
| Bronze | `bronze/schema.yml` | Present |
| Silver | `silver/schema.yml` | Present |
| Gold | `gold/schema.yml` | Present |

### `additional_chain_metadata` Documentation

| Layer | Model | Description | Status |
|-------|-------|-------------|--------|
| Bronze | transactions | Lists all `l1_settlement_data.*` subfields | PASS |
| Bronze | events | "NULL for Soneium L2 — no chain-specific event fields" | PASS |
| Silver | events | "NULL for Soneium L2, passed through from Bronze" | PASS |
| Gold | events | "NULL for Soneium — no chain-specific event data" | PASS |

### Test Definitions

| Layer | Tests |
|-------|-------|
| RAW | `unique_combination_of_columns` on PKs, `not_null` on `transaction_hash`, `block_timestamp` |
| Bronze | `equal_rowcount` vs RAW, `timestamp_range_match` vs RAW, FK to RAW |
| Silver | `timestamp_range_match` vs Bronze, FK to `bronze_soneium_transactions` |
| Gold | `equal_rowcount` vs upstream (Bronze for txns, Silver for events), FK to Bronze |

---

## Phase 7: Project Config + Seeds

### dbt_project.yml

- Layer config: RAW/BRONZE/SILVER/GOLD with correct database/schema/materialization. PASS.
- `evm_chains` variable: `enabled: true`, `fact_types: ["events", "transactions"]`. PASS.

### Chain Seed

| Field | Value | Status |
|-------|-------|--------|
| chain_id_number | 1868 | Correct |
| native_token_symbol | ETH | Correct |
| native_token_decimals | 18 | Correct |
| coingecko_id | ethereum | Correct (uses ETH) |
| chain_type | layer-2 | Correct |
| tech_stack | op-stack | Correct |
| da_layer | ethereum | Correct |
| settlement_chain_id | 1 | Correct (Ethereum mainnet) |

### Protocol Contracts

No contracts defined. Acceptable — Soneium is a newer chain with no specialty models yet. Legacy bridge contract `0xeb9bf100225c214Efc3E7C651ebbaDcF85177607` documented for future migration.

---

## Phase 8: Cross-Chain Consistency

### Soneium vs Ink (Goldsky OP Stack Reference)

| Component | Comparison | Result |
|-----------|-----------|--------|
| RAW transactions columns | Identical | PASS |
| RAW events columns | Identical | PASS |
| Bronze `additional_chain_metadata` domains | Both: `l1_settlement_data` + `blobs` | PASS |
| Bronze hash fields | Same 21 fields for txns, 6 fields for events | PASS |
| Gold transactions columns | Identical 24-column schema | PASS |
| Gold events columns | Identical column set | PASS |
| Silver pattern | Both: events ACTIVE, transactions DEPRECATED | PASS |

**No unexplained differences.** Soneium is a clean 1:1 structural match with Ink.

---

## Changes from Previous Report

The previous report (2026-02-10) was based on the pre-refactor pattern. Key changes:

| Old Finding | Current State |
|-------------|---------------|
| Override columns (`has_override`, `override_event_type`, `override_decoded_log`) added to events | **Removed.** Replaced by `additional_chain_metadata` pattern. No override columns anywhere. |
| Individual L1 fee columns at Bronze | **Packed** into `additional_chain_metadata:l1_settlement_data` domain |
| L1 metadata JSON column (`l1_transaction_metadata`) | **Replaced** by `additional_chain_metadata` VARIANT |
| Gold had full Bronze column set | **Slim** 24-column Gold transactions |

---

*Generated by `/validate-final-chain-migration soneium` — God PR #3079 re-validation*
