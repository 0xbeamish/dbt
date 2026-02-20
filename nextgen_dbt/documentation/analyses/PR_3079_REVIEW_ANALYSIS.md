# PR #3079 Review Analysis: NextGen Medallion Architecture for 22 EVM Chains

**Reviewed:** 2026-02-17
**PR:** [#3079](https://github.com/Artemis-xyz/dbt/pull/3079) — `akhil/nextgen-god-branch → main`
**Scope:** 379 files, +21,552 / -8,718 lines, 91 commits across 31 sessions

---

## 1. Chain × Provider × Fact Type Matrix

### Provider Assignment

| Chain | Provider | Chain Type | Tech Stack |
|-------|----------|-----------|------------|
| Ethereum | Flipside | L1 | — |
| Arbitrum | Flipside | L2 | Arbitrum Nitro |
| Avalanche | Flipside | L1 | — |
| BSC | Flipside | L1 | — |
| Gnosis | Flipside | L1 | — |
| Optimism | Flipside | L2 | OP Stack |
| Polygon | Flipside | L1 | — |
| Abstract | Goldsky | L2 | ZKsync |
| Berachain | Goldsky | L1 | — |
| Celo | Goldsky | L2 | OP Stack |
| HyperEVM | Goldsky | L2 | — |
| Ink | Goldsky | L2 | OP Stack |
| Linea | Goldsky | L2 | — |
| Plasma | Goldsky | L2 | OP Stack |
| Soneium | Goldsky | L2 | OP Stack |
| Story | Goldsky | L1 | — |
| Tempo | Goldsky | L1 | — |
| Unichain | Goldsky | L2 | OP Stack |
| Worldchain | Goldsky | L2 | OP Stack |
| Kaia | Dune | L1 | — |
| Monad | Dune | L1 | — |
| Sei | Dune | L1 | — |

### Fact Types per Chain

| Chain | Blocks | Events | Traces | Transactions |
|-------|--------|--------|--------|-------------|
| Ethereum | Y | Y | Y | Y |
| Arbitrum | Y | Y | Y | Y |
| Avalanche | Y | Y | Y | Y |
| BSC | Y | Y | Y | Y |
| Gnosis | Y | Y | Y | Y |
| Optimism | Y | Y | Y | Y |
| Polygon | Y | Y | Y | Y |
| Abstract | Y | Y | — | Y |
| Berachain | Y | Y | — | Y |
| Celo | Y | Y | Y | Y |
| HyperEVM | Y | Y | Y | Y |
| Ink | Y | Y | Y | Y |
| Linea | Y | Y | Y | Y |
| Plasma | Y | Y | Y | Y |
| Soneium | — | Y | — | Y |
| Story | Y | Y | — | Y |
| Tempo | Y | Y | — | Y |
| Unichain | Y | Y | Y | Y |
| Worldchain | Y | Y | Y | Y |
| Kaia | Y | Y | Y | Y |
| Monad | — | Y | Y | Y |
| Sei | Y | Y | Y | Y |

---

## 2. `additional_chain_metadata` Packing Conventions

The `additional_chain_metadata` VARIANT column follows a domain-based nesting pattern. Each top-level key represents a logical domain of chain-specific data.

### 2.1 Domain Definitions

| Domain Key | Purpose | Used By |
|-----------|---------|---------|
| `l1_settlement_data` | L1 data posting costs for L2 rollups | L2 transactions |
| `l1_to_l2_deposits_data` | L1→L2 deposit fields (mint, source_hash) | Optimism transactions |
| `blobs` | EIP-4844 blob gas fields | Most transactions |
| `chain_specific_fees` | Non-standard fee mechanics | Kaia, Arbitrum, Celo, Sei, Monad |
| `receipt_metadata` | Block receipt trie data | Abstract (ZKsync) |
| `ingestion_metadata` | Snowpipe pipeline tracking | Plasma |
| `decoded_event_data` | Pre-decoded event payloads (replaces override columns) | Tempo events (via Silver) |

### 2.2 Transactions: `l1_settlement_data` by Chain

This is the most important domain for L2 economics. The gold transactions layer extracts `l1_fee` from this path for cross-chain comparisons.

| Chain | `l1_fee` | `l1_gas_used` | `l1_gas_price` | `l1_fee_scalar` | `l1_blob_base_fee` | `l1_blob_base_fee_scalar` | `l1_base_fee_scalar` | Notes |
|-------|----------|---------------|----------------|-----------------|---------------------|---------------------------|----------------------|-------|
| **Optimism** | Y | Y | Y | Y | Y | Y | Y | Full OP Stack L1 cost breakdown |
| **Ink** | Y | Y | Y | Y | Y | Y | Y | Same as Optimism |
| **Plasma** | Y | Y | Y | Y | Y | — | — | Missing blob/base fee scalars |
| **Soneium** | Y | Y | Y | Y | Y | Y | Y | Same as Optimism |
| **Worldchain** | Y | Y | Y | Y | Y | Y | Y | Same as Optimism |
| **Unichain** | Y | Y | Y | Y | Y | Y | Y | Same as Optimism |
| **Abstract** | Y | Y | Y | Y | Y | — | — | ZKsync stack |
| **HyperEVM** | Y | Y | Y | Y | Y | — | — | Missing scalars |
| **Linea** | — | — | — | — | — | — | — | No l1_settlement_data (see note) |
| **Celo** | — | — | — | — | — | — | — | L1-like, no L1 settlement |
| **Arbitrum** | — | Y | — | — | — | — | — | **BUG: `l1_fee` not packed** |

**Arbitrum gap:** Flipside provides `gas_used_for_l1` and `l1_block_number` but NOT `l1_fee` as a direct field. The bronze model packs `l1_gas_used` and `l1_block_number` but not `l1_fee`. The gold layer tries to extract `l1_settlement_data:l1_fee` which returns NULL.

**L1 chains** (Ethereum, Avalanche, BSC, Polygon, Gnosis, Berachain, Story, Tempo, Kaia, Monad, Sei): No `l1_settlement_data` domain. Gold extraction returns NULL as expected.

### 2.3 Transactions: `blobs` Domain

| Chain | `max_fee_per_blob_gas` | `blob_gas_used` | `blob_gas_price` | `blob_versioned_hashes` | Notes |
|-------|------------------------|-----------------|-------------------|------------------------|-------|
| **Ethereum** | Y | Y | Y | Y | Full blob support (Flipside) |
| **BSC** | Y | Y | Y | Y | Full blob support (Flipside) |
| **Goldsky L2s** | Y | — | — | — | Only max_fee_per_blob_gas |
| **L1 chains** | — | — | — | — | No blob data |

### 2.4 Transactions: `chain_specific_fees` Domain

| Chain | Fields | Purpose |
|-------|--------|---------|
| **Arbitrum** | `timeboosted` | Express lane auction flag |
| **Kaia** | `fee_payer`, `priority_fee_per_gas` | Delegated fee payer (Klaytn heritage) |
| **Celo** | `gateway_fee`, `gateway_fee_recipient`, `fee_currency` | Celo-specific gas currency |
| **Sei** | `priority_fee_per_gas` | Validator tip |
| **Monad** | `priority_fee_per_gas`, `authorization_list` | EIP-7702 delegation |

### 2.5 Events: `decoded_event_data` Domain

| Chain | Has Decoded Events | Source |
|-------|-------------------|--------|
| **Tempo** | Y — TIP-20 transfers | Silver layer joins `bronze_tempo_tip20_transfers` |
| **All others** | NULL | No chain-specific event decoding |

This domain replaces the legacy `has_override` / `override_event_type` / `override_decoded_log` columns. See Section 4 for migration details.

---

## 3. Silver Layer Status: Active vs Deprecated

The Silver layer was originally required for all chains to enrich events with transaction addresses (`tx_from_address`, `tx_to_address`). An optimization pass deprecated Silver where the enrichment is unnecessary.

### Decision Rule

| Provider | tx addresses in events? | Silver Events Status |
|----------|------------------------|---------------------|
| **Flipside** | Yes (in RAW) | **Deprecated** — Gold reads Bronze directly |
| **Dune** | Yes (in RAW logs) | **Deprecated** — Gold reads Bronze directly |
| **Goldsky** | No | **Active** — Silver joins to transactions for enrichment |

### Per-Chain Status

| Status | Chains |
|--------|--------|
| **Active** (Silver required) | Abstract, Berachain, Celo, HyperEVM, Ink, Linea, Optimism*, Plasma, Soneium, Story, Tempo, Unichain, Worldchain |
| **Deprecated** (`enabled: false`) | Arbitrum, Avalanche, BSC, Ethereum, Gnosis, Kaia, Polygon, Sei |

*Optimism uses Flipside but has an active Silver layer — likely for legacy reasons or L1→L2 deposit enrichment.

### Deprecated Silver Pattern

Deprecated models use this stub:
```sql
{{ config(enabled=false) }}
-- DEPRECATED: Silver layer has been eliminated for this model
select null as deprecated
```

---

## 4. Override Column Migration

### Background

The legacy per-chain events pipeline used three top-level columns for decoded event data:

```sql
has_override       -- boolean: true when decoded log is populated
override_event_type -- varchar: e.g., 'genesis_transfer', 'tip20_transfer'
override_decoded_log -- variant: pre-computed decoded log JSON
```

These columns were consumed by:
- `fact_evm_events.sql` (unified events layer)
- `fact_evm_decoded_events.sql` (decoded events with UDF bypass)

### New Pattern

Override data is now packed into `additional_chain_metadata:decoded_event_data`:

```sql
-- Tempo Silver layer example (silver_tempo_events.sql)
IFF(tip20.transaction_hash IS NOT NULL,
    object_construct_keep_null(
        'decoded_event_data', object_construct_keep_null(
            'event_type', 'tip20_transfer',
            'decoded_log', tip20.override_decoded_log
        )
    ),
    null::variant
) as additional_chain_metadata
```

### Current State

| Component | Status |
|-----------|--------|
| Per-chain bronze/gold events | Override columns **removed** (replaced by `additional_chain_metadata`) |
| `fact_evm_events.sql` (unified) | **Disabled** (`+enabled: false`) — still references old `has_override` columns |
| `fact_evm_decoded_events.sql` (core) | **Disabled** (`+enabled: false`) — still references old columns |
| Observability models | **Disabled** — depend on unified layer |

### P0 Migration Plan

Tracked in `TECHDEBT_TODO.md` and `01_fix-build-blocking-override-refs.md`:

1. Refactor `fact_evm_events.sql` to extract from `additional_chain_metadata:decoded_event_data`
2. Refactor `fact_evm_decoded_events.sql` to use `additional_chain_metadata:decoded_event_data:decoded_log`
3. Re-enable unified layer, core layer, and observability

---

## 5. Provider-Specific Quirks Reference

### 5.1 Flipside

| Quirk | Solution | Affected Layers |
|-------|----------|----------------|
| Gas prices in Gwei (not Wei) | Multiply by `1e9` in Bronze | Bronze transactions |
| `fact_event_logs_id` as event ID | Map to `source_unique_id` | Bronze events |
| `fact_transactions_id` as tx ID | Map to `source_unique_id` | Bronze transactions |
| `tx_position` naming | Rename to `transaction_index` | Bronze transactions |
| `origin_from_address` / `origin_to_address` | Rename to `tx_from_address` / `tx_to_address` | Bronze events |
| Timestamps already UTC `timestamp_ntz` | No conversion needed | All layers |

### 5.2 Goldsky (Parquet)

| Quirk | Solution | Affected Layers |
|-------|----------|----------------|
| Values as hex/decimal strings | `goldsky_hex_to_number()` macro in Bronze CTE | Bronze transactions |
| `block_timestamp` as Unix epoch integer | `to_timestamp(parquet_raw:block_timestamp::number)` in RAW | RAW |
| Blocks use `number`/`hash` (not `block_number`/`block_hash`) | `parquet_raw:number`, `parquet_raw:hash` in RAW | RAW blocks |
| Topics as comma-separated string | `SPLIT(topics, ',')` in Bronze | Bronze events |
| No tx addresses in event logs | Silver layer joins to transactions | Silver events |
| `id` field as event/tx ID | Map to `source_unique_id` | Bronze all types |

### 5.3 Dune

| Quirk | Solution | Affected Layers |
|-------|----------|----------------|
| Timestamps in `America/Los_Angeles` timezone | `CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time)` | Bronze |
| `value_binary` as 64-char hex string | `try_to_number(ltrim(nullif(...)), repeat('X', len))` | Bronze transactions |
| Kaia tx_type as string (`TxTypeLegacyTransaction`) | CASE statement mapping to EIP-2718 numeric IDs | Bronze transactions |
| `cumulative_gas_used` not provided | Window function `SUM(gas_used) OVER (PARTITION BY block ORDER BY index)` | Bronze transactions |
| No event ID field | `md5(concat(tx_hash, '\|', event_index))` | Bronze events |
| `BLOCK_DATE` provided directly | Use directly (no computation needed) | Bronze events |
| tx addresses already in logs | No Silver enrichment needed | Bronze events |

### 5.4 Hex Conversion Bug Fix (P2-2)

The `goldsky_hex_to_number` macro had a critical bug:

```sql
-- BEFORE (buggy): treats 16 as PRECISION, not base
try_to_number(trim(column), 16)

-- AFTER (fixed): proper hex→number via format string
try_to_number(
    nullif(ltrim(nullif(replace(upper(trim(column)), '0X', ''), ''), '0'), ''),
    repeat('X', greatest(length(...), 1))
)
```

The second argument to `try_to_number` is the **format string** (e.g., `'XXXX'` for 4-digit hex), not the base. The fix strips the `0x` prefix, trims leading zeros, and builds a matching `X`-repeat format string.

---

## 6. Gold Layer Standard Column Lists

### 6.1 Gold Transactions (24 columns)

```
block_number, block_timestamp, block_date,
transaction_hash, from_address, to_address, origin_function_signature,
value, tx_fee, tx_succeeded,
gas_used, effective_gas_price, transaction_index,
chain, artemis_chain_id,
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas, value_precise_raw,
l1_fee,           -- Unpacked from additional_chain_metadata (NULL for L1 chains)
input_data,
ingested_at, source_row_hash
```

### 6.2 Gold Events (~27 columns)

```
block_number, block_timestamp, block_date,
transaction_hash, transaction_index, event_index,
contract_address, topics, topic_0, topic_1, topic_2, topic_3, data, event_removed,
origin_function_signature,  -- NULL for Goldsky/Dune (schema alignment)
tx_succeeded,               -- NULL for Goldsky/Dune (schema alignment)
topic_data,
tx_from_address, tx_to_address,
additional_chain_metadata,
artemis_chain_id, chain, vm_type,
source_system,
ingested_at, updated_at, source_row_hash
```

### 6.3 Gold Blocks (41 columns)

```
-- Identity (4)
block_number, block_hash, block_timestamp, block_date
-- Metrics (2)
transaction_count, size
-- Producer (1)
miner
-- Header (3)
mix_hash, extra_data, parent_hash
-- Gas Economics (5)
gas_used, gas_limit, base_fee_per_gas, blob_gas_used, excess_blob_gas
-- PoW/Consensus (5)
difficulty, total_difficulty, sha3_uncles, uncle_blocks, nonce
-- State Proofs (4)
receipts_root, state_root, transactions_root, logs_bloom
-- Post-Merge (4)
parent_beacon_block_root, withdrawals, withdrawals_root, requests_hash
-- Chain-Specific (1)
additional_chain_metadata
-- Builder Enrichment (4)
builder_name, builder_censors, builder_entity, builder_category
-- Computed (1)
block_burn
-- Metadata (7)
artemis_chain_id, chain, vm_type, source_system, ingested_at, updated_at, source_row_hash
```

### 6.4 Gold Traces (~34 columns)

```
block_number, block_timestamp, block_date,
transaction_hash, transaction_index, trace_index,
from_address, to_address, input, output, type, identifier,
sub_traces, value, value_precise_raw, value_precise, value_hex,
gas, gas_used,
tx_from_address, tx_to_address, origin_function_signature,
trace_succeeded, error_reason, revert_reason, tx_succeeded,
additional_chain_metadata,
artemis_chain_id, chain, vm_type,
source_system, ingested_at, updated_at, source_row_hash
```

---

## 7. Issues Found and Resolution Status

### Blockers

| # | Issue | Severity | Status |
|---|-------|----------|--------|
| 1 | Duplicate `protocol_code` entries in `protocols_seed.csv` (`inverse` ×3, `ondo` ×2) | Blocker | **Open** — needs deduplication |
| 2 | Arbitrum gold transactions extracts `l1_fee` from `l1_settlement_data` but bronze doesn't pack it | Blocker | **Open** — Flipside doesn't provide `l1_fee` for Arbitrum |

### Suggestions

| # | Issue | Severity | Status |
|---|-------|----------|--------|
| 3 | Monad missing from `protocols_seed.csv` | Suggestion | **Open** |
| 4 | Tempo `da_layer=reth` in `chains_seed.csv` — likely wrong | Suggestion | **Open** — needs team verification |
| 5 | `silver_capiq_estimates.sql` changed from incremental to full table rebuild | Suggestion | **Open** — needs cost verification |
| 6 | `on_schema_change` missing from all 348 incremental models | Suggestion | Tracked as P2 in `TECHDEBT_TODO.md` |
| 7 | Mixed concerns (stablecoin/equities/screener changes bundled) | Suggestion | Acknowledged — god-branch workflow |

### Tracked Tech Debt (from `TECHDEBT_TODO.md`)

| Priority | Item | PR Plan |
|----------|------|---------|
| **P0** | Fix stale override column refs in `fact_evm_events` and `fact_evm_decoded_events` | `01_fix-build-blocking-override-refs.md` |
| **P1** | Gold layer deduplication (81 files → macros + thin wrappers) | `03-06_gold-*-template.md` |
| **P1** | Utility macros (`get_chain_assignment`, `compute_topic_data`, etc.) | `02_create-utility-macros.md` |
| **P2** | Extract row hash macro from 88 bronze files | `07_row-hash-macro.md` |
| **P2** | Add `cluster_by`, `tags`, `on_schema_change` to all models | `08_add-config-properties.md` |
| **P3** | Schema.yml for unified models, stale comment cleanup | `09_schema-yml-cleanup.md` |

---

## 8. Warehouse Sizing Convention

All chains follow the pattern `NEXTGEN_<CHAIN>_SMALL` for gold models with `dynamic_warehouse_prehook` to scale up:

```sql
snowflake_warehouse='NEXTGEN_<CHAIN>_SMALL',
pre_hook=[dynamic_warehouse_prehook('NEXTGEN_<CHAIN>_SMALL', 'NEXTGEN_<CHAIN>_XL')],
```

Exception: Arbitrum events uses `MEDIUM` → `2XL`:
```sql
snowflake_warehouse='NEXTGEN_ARBITRUM_MEDIUM',
pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ARBITRUM_MEDIUM', 'NEXTGEN_ARBITRUM_2XL')],
```

---

## 9. Row Hash Pattern

All bronze models use MD5 hash of mutable content fields for incremental change detection.

### Principles

1. **Exclude immutable blockchain data** — block_number, block_timestamp, transaction_hash, event_index, nonce, tx_type (never change once confirmed)
2. **Exclude metadata** — ingested_at, updated_at, source_system, source_row_hash, computed fields
3. **Exclude unique keys** — transaction_hash, [event_index], [trace_index]
4. **Include mutable/correctable content** — addresses, values, gas fields, input data, access lists
5. **Use `normalize_numeric_for_hash()` for FLOAT columns** — prevents spurious hash changes from floating-point precision
6. **Hash individual topic VARCHAR fields** — not VARIANT arrays, to avoid serialization inconsistencies

### Example (Bronze Events)

```sql
md5(concat_ws('|',
    coalesce(lower(contract_address), ''),
    coalesce(tx_from_address, ''),
    coalesce(tx_to_address, ''),
    coalesce(topic_0, ''),
    coalesce(topic_1, ''),
    coalesce(topic_2, ''),
    coalesce(topic_3, ''),
    coalesce(data, '')
)) as source_row_hash
```

---

*Generated from PR #3079 review on 2026-02-17*
