# Chain Migration Validation Report: Worldchain

## Summary
- **Migration Date:** 2026-02-03 (original); 2026-02-18 (God PR re-validation)
- **Validator:** Claude Code (automated)
- **Data Provider:** Goldsky
- **Chain Type:** L2 (OP Stack), chain_id=480, settlement on Ethereum
- **Reference Chain:** Ink (Goldsky OP Stack)
- **Status:** PASS

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | PASS | All 11 legacy models traced — all derivations, no true data gaps |
| 2. RAW Layer | PASS | No forbidden patterns; clean type-cast-only extraction |
| 3. Bronze Layer | PASS | `additional_chain_metadata` correctly packs `l1_settlement_data` + `blobs` domains |
| 4. Silver Layer | PASS | Blocks/Transactions disabled; Events/Traces active for tx address enrichment |
| 5. Gold Layer | PASS | 24-column slim transactions; `l1_fee` correctly unpacked |
| 6. Schema.yml | PASS | All 4 layers documented; `additional_chain_metadata` described with domains |
| 7. Project Config | PASS | Enabled with all 4 fact types |
| 8. Cross-Chain Consistency | PASS | Exact structural match with Ink reference |

---

## Phase 1: Legacy Completeness & Data Gap Assessment

### Legacy Model Inventory

**`models/staging/worldchain/`** (10 models):

| Legacy Model | Ultimate Source | Classification | Nextgen Placement |
|---|---|---|---|
| `fact_worldchain_transactions` | `source("PROD_LANDING", "raw_worldchain_transactions_parquet")` | **Derivation** — data IS in Gold transactions | Core pipeline (migrated) |
| `fact_worldchain_events` | `clean_goldsky_events_v2` macro → Goldsky logs parquet | **Derivation** — data IS in Gold events | Core pipeline (migrated) |
| `fact_worldchain_decoded_events` | `decode_artemis_events` macro → decoded Goldsky events | **Derivation** — decoded `fact_event_logs` | Decoded events layer (post-Gold) |
| `fact_worldchain_bridge_transfers` | decoded L1 Superchain bridge events + `fact_worldchain_bridge_complete_transfers` | **Derivation** — decoded events + cross-chain | Bridge pipeline (post-Gold) |
| `fact_worldchain_bridge_complete_transfers` | `combine_l1_l2_transfers` macro → L1+L2 bridge events | **Derivation** — decoded events | Bridge pipeline (post-Gold) |
| `fact_worldchain_bridge_flows` | `fact_worldchain_bridge_complete_transfers` | **Derivation** — aggregation | Analytics layer |
| `fact_worldchain_l1_bridge_transfers` | `get_superchain_l1_native_bridges` → Ethereum L1 events at `0x4704...` | **Cross-chain** — Ethereum L1 observation | Cross-chain pipeline |
| `fact_worldchain_l2_bridge_transfers` | `get_superchain_l2_native_bridges_goldsky` → Goldsky events | **Derivation** — decoded events | Decoded events layer (post-Gold) |
| `fact_worldchain_fundamental_metrics` | Ethereum L1 cost (cross-chain) + `get_goldsky_chain_fundamental_metrics` + CoinGecko price | **Analytics** — aggregation + cross-chain | Metrics layer |
| `fact_worldchain_daily_dex_volumes` | `dune_dex_volumes` macro → Dune DEX data | **Derivation** — external DEX aggregation | Analytics layer |

**`models/projects/worldchain/`** (1 model):

| Legacy Model | Ultimate Source | Classification | Nextgen Placement |
|---|---|---|---|
| `ez_worldchain_metrics` | `fact_worldchain_fundamental_metrics` + `fact_worldchain_daily_dex_volumes` + CoinGecko | **Analytics** — metrics rollup | Metrics layer |

### Verdict

**No true data gaps.** All 11 legacy models are derivations of data already captured in the nextgen Gold layer (events, transactions) or external analytics sources (Dune DEX, CoinGecko, Ethereum L1 observation). No genesis tack-in files, no pre-provider data stitching needed.

**Dependency chain for metrics parity:** Gold → decoded events (bottleneck) → bridge/DEX/revenue → `ez_worldchain_metrics`. The bottleneck is the decoded events layer, not the core pipeline.

---

## Phase 2: RAW Layer Validation

### Forbidden Pattern Scan

| Pattern | Result |
|---------|--------|
| `null::` (NULL-padding) | NONE |
| `LOWER()` | Comments only (no actual transforms) |
| `::date as` / `md5(` / `concat_ws` (computed columns) | NONE |

### Goldsky Phantom Column Check

| Column | Worldchain | Ink | Status |
|--------|-----------|-----|--------|
| `reward_type` (traces) | Removed (confirmed phantom via LATERAL FLATTEN) | Removed (phantom) | Correct |
| `trace_id` (traces) | Extracted, used as RAW unique_key | Removed (phantom for Ink) | OK — may exist in Worldchain parquet; Bronze uses computed `trace_index` regardless |
| `error` (traces) | Extracted | Extracted | Both have it |

### Cross-Provider RAW Comparison (vs Ink)

**RAW Transactions:** Identical column set (28 data columns + 2 audit columns). All L1 fee fields present: `receipt_l1_fee`, `receipt_l1_gas_used`, `receipt_l1_gas_price`, `receipt_l1_fee_scalar`, `receipt_l1_blob_base_fee`, `receipt_l1_blob_base_fee_scalar`, `receipt_l1_base_fee_scalar`, `max_fee_per_blob_gas`.

**RAW Blocks:** Same core columns. Both have `filename_snowpipe` + `load_timestamp_utc_snowpipe` Snowpipe metadata.

**RAW Events:** Identical column set.

**RAW Traces:** Worldchain has `trace_id` (Ink removed it) + Snowpipe metadata columns. Explainable difference.

---

## Phase 3: Bronze Layer Validation

### Standard Transformation Checklist

| Transformation | blocks | transactions | events | traces |
|----------------|--------|-------------|--------|--------|
| LOWER() on addresses | miner | transaction_hash, from, to, receipt_contract_address | transaction_hash, contract_address | transaction_hash, from, to |
| `block_timestamp::date as block_date` | Yes | Yes | Yes | Yes |
| Chain metadata cross join (`gold_chains_metadata`) | Yes | Yes | Yes | Yes |
| `source_row_hash` (md5) | Yes | Yes | Yes | Yes |
| `source_unique_id` | Yes | Yes | Yes | Yes |

### `additional_chain_metadata` Assessment

| Fact Type | Expression | Domains | Correct? |
|-----------|-----------|---------|----------|
| **Blocks** | `null::variant` | None | Yes — no chain-specific block fields |
| **Transactions** | `object_construct_keep_null(...)` | `l1_settlement_data` (7 fields), `blobs` (1 field) | Yes — full OP Stack L1 fee set |
| **Events** | `null::variant` | None | Yes — no chain-specific event fields |
| **Traces** | `null::variant` | None | Yes — no chain-specific trace fields |

**`l1_settlement_data` domain contents (transactions):**
- `l1_fee` — Total L1 data posting fee in Wei
- `l1_gas_used` — Estimated L1 gas for tx data
- `l1_gas_price` — L1 base fee at L2 tx processing time
- `l1_fee_scalar` — L1 fee multiplier (nil post-Ecotone)
- `l1_blob_base_fee` — L1 blob gas price (post-Ecotone)
- `l1_blob_base_fee_scalar` — Blob gas cost scalar (post-Ecotone)
- `l1_base_fee_scalar` — L1 base fee scalar (post-Ecotone)

**`blobs` domain contents (transactions):**
- `max_fee_per_blob_gas` — Max fee per blob gas unit (EIP-4844)

**Cross-check vs Ink reference:** Exact domain match.

**`additional_chain_metadata` NOT in `source_row_hash`:** Confirmed. Hash uses individual field values (`l1_fee_converted`, `l1_gas_used_converted`, etc.), not the VARIANT.

### Stale Override Columns

No `has_override`, `override_event_type`, or `override_decoded_log` found anywhere in the worldchain models.

### Unique Key Validation

| Table | Expected | Actual | Status |
|-------|----------|--------|--------|
| blocks | `"block_number"` (string) | `"block_number"` | PASS |
| transactions | `"transaction_hash"` (string) | `"transaction_hash"` | PASS |
| events | `["transaction_hash", "event_index"]` (array) | `["transaction_hash", "event_index"]` | PASS |
| traces | `["transaction_hash", "trace_index"]` (array) | `["transaction_hash", "trace_index"]` | PASS |

---

## Phase 4: Silver Layer Validation

### Silver Status

| Model | Status | Rationale |
|-------|--------|-----------|
| `silver_worldchain_blocks` | DISABLED | No enrichment needed; Gold reads Bronze directly |
| `silver_worldchain_transactions` | DISABLED | No enrichment needed; Gold reads Bronze directly |
| `silver_worldchain_events` | ACTIVE | Goldsky limitation: tx_from/tx_to not in logs → LEFT JOIN to Bronze transactions |
| `silver_worldchain_traces` | ACTIVE | Goldsky limitation: tx_from/tx_to not in traces → LEFT JOIN to Bronze transactions |

Matches expected Goldsky provider pattern (same as Ink, Berachain, Plasma).

### `additional_chain_metadata` Passthrough

- Silver events: `e.additional_chain_metadata` — direct passthrough from Bronze (NULL for events)
- Silver traces: `t.additional_chain_metadata` — direct passthrough from Bronze (NULL for traces)

### Silver Hash Chaining

Both active Silver models chain from Bronze hash correctly:

```sql
-- Silver events
md5(concat_ws('|',
    e.source_row_hash,  -- Bronze hash chained
    coalesce(lower(t.to_address), ''),
    coalesce(lower(t.from_address), ''),
    coalesce(t.origin_function_signature, ''),
    coalesce(t.tx_succeeded::varchar, '')
))

-- Silver traces (identical pattern)
md5(concat_ws('|',
    t.source_row_hash,  -- Bronze hash chained
    coalesce(lower(tx.to_address), ''),
    coalesce(lower(tx.from_address), ''),
    coalesce(tx.origin_function_signature, ''),
    coalesce(tx.tx_succeeded::varchar, '')
))
```

---

## Phase 5: Gold Layer Validation

### Configuration Check

| Setting | blocks | transactions | events | traces |
|---------|--------|-------------|--------|--------|
| materialized | incremental | incremental | incremental | incremental |
| incremental_strategy | merge | merge | merge | merge |
| cluster_by | `["block_date"]` | `["block_date"]` | `["block_date"]` | `["block_date"]` |
| warehouse | `NEXTGEN_WORLDCHAIN_SMALL` | `NEXTGEN_WORLDCHAIN_SMALL` | `NEXTGEN_WORLDCHAIN_SMALL` | `NEXTGEN_WORLDCHAIN_SMALL` |
| pre_hook | dynamic_warehouse_prehook | dynamic_warehouse_prehook | dynamic_warehouse_prehook | dynamic_warehouse_prehook |
| database | GOLD | GOLD | GOLD | GOLD |
| schema | WORLDCHAIN | WORLDCHAIN | WORLDCHAIN | WORLDCHAIN |
| reads from | Bronze | Bronze | Silver | Silver |

### Gold Transactions — `l1_fee` Extraction

```sql
additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee
```

Present and correct.

### Gold Transactions — 24-Column Schema

```
1.  block_number                 13. transaction_index
2.  block_timestamp              14. chain
3.  block_date                   15. artemis_chain_id
4.  transaction_hash             16. tx_type
5.  from_address                 17. gas_price
6.  to_address                   18. max_fee_per_gas
7.  origin_function_signature    19. max_priority_fee_per_gas
8.  value                        20. value_precise_raw
9.  tx_fee                       21. l1_fee
10. tx_succeeded                 22. input_data
11. gas_used                     23. ingested_at
12. effective_gas_price          24. source_row_hash
```

Exact 24-column match with Ink reference.

### Gold Events/Traces/Blocks — `additional_chain_metadata` Passthrough

All Gold models pass through `additional_chain_metadata` as a column (not unpacked).

### No Stale Columns

No `has_override`, `override_event_type`, `override_decoded_log`, or separate `builder_entity`/`builder_category` in Gold transactions.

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
| Bronze | transactions | Lists all 7 `l1_settlement_data` fields | PASS |
| Bronze | events | "NULL for World Chain L2" | PASS |
| Bronze | traces | "NULL for Worldchain traces" | PASS |
| Bronze | blocks | "NULL for Worldchain L2" | PASS |
| Gold | events | "NULL for World Chain L2" | PASS |
| Gold | traces | "NULL for Worldchain traces" | PASS |
| Gold | blocks | "NULL for Worldchain" | PASS |

### Test Definitions

| Layer | Test Types |
|-------|-----------|
| RAW | `unique_combination_of_columns` (PK), `not_null` (key columns) |
| Bronze | `equal_rowcount` (vs RAW), `timestamp_range_match`, `relationships` (FK to RAW) |
| Silver | `timestamp_range_match` (vs Bronze), `relationships` (FK to Bronze transactions) |
| Gold | `equal_rowcount` (vs upstream), `relationships` (FK), `compare_to_legacy` (disabled by default) |

---

## Phase 7: Project Config + Seeds

### dbt_project.yml

```yaml
- name: "worldchain"
  model_ref: "gold_worldchain"
  enabled: true
  fact_types: ["blocks", "events", "traces", "transactions"]
```

All 4 fact types enabled.

### Chain Seed

| Field | Value | Verified |
|-------|-------|----------|
| chain | worldchain | Yes |
| vm_type | evm | Yes |
| chain_id_number | 480 | Yes (ChainList) |
| native_token_symbol | ETH | Yes |
| native_token_decimals | 18 | Yes |
| chain_type | layer-2 | Yes |
| tech_stack | op-stack | Yes |
| settlement_chain_id | 1 (Ethereum) | Yes |
| is_active | TRUE | Yes |

### Protocol Contracts

No worldchain-specific contracts in `protocol_contracts_seed.csv`. Acceptable for initial core migration — contracts should be added when specialty models (bridge, stablecoins, DEX) are migrated.

---

## Phase 8: Cross-Chain Consistency (vs Ink Reference)

### Bronze Transactions Schema Comparison

| Column/Feature | Worldchain | Ink | Match? |
|----------------|-----------|-----|--------|
| Core transaction columns | 24 output cols | 24 output cols | Yes |
| `additional_chain_metadata` domains | `l1_settlement_data` + `blobs` | `l1_settlement_data` + `blobs` | Yes |
| `l1_settlement_data` fields | 7 fields | 7 fields | Yes |
| `blobs` fields | `max_fee_per_blob_gas` | `max_fee_per_blob_gas` | Yes |
| `source_row_hash` components | 21 hash inputs (incl L1 + scalars) | 21 hash inputs | Yes |
| `goldsky_hex_to_number` usage | All numeric fields | All numeric fields | Yes |

### Gold Transactions Schema Comparison

Identical 24-column output. `l1_fee` unpacked the same way: `additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee`.

### Silver Layer Pattern

Both chains: blocks/transactions DISABLED, events/traces ACTIVE (tx addr enrichment via LEFT JOIN to Bronze transactions). Identical pattern.

---

## Issues Found

**None.** All validation phases passed with no P0 or P1 issues.

## P2 Informational Items

| # | Item |
|---|------|
| 1 | **No true data gaps.** All 11 legacy models are derivations. Bottleneck for metrics parity is decoded events layer, not core pipeline. |
| 2 | **No protocol contracts in seed.** Expected for initial migration. Key addresses to add when specialty models migrate: Superchain bridge `0x470458C91978D2d929704489Ad730DC3E3001113`, L1 batch poster contracts `0xff00000000000000000000000000000000000480` and `0x069c4c579671f8c120b1327a73217D01Ea2EC5ea`. |
| 3 | **`trace_id` in RAW traces.** Worldchain extracts `trace_id` from parquet (Ink removed it as phantom). May be a legitimate field for Worldchain. Not blocking — Bronze computes `trace_index` via ROW_NUMBER regardless. |
| 4 | **Clean Ink reference match.** Worldchain is a 1:1 structural match with Ink (Goldsky OP Stack reference). Same RAW columns, same `additional_chain_metadata` domains, same 24-column Gold schema, same Silver active/disabled pattern. |
