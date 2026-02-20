# Ethereum — NextGen Migration Validation Report

**Chain:** Ethereum (L1, PoS — canonical Flipside reference)
**Provider:** Flipside
**PR:** #3079 (`akhil/nextgen-god-branch`)
**Validated:** 2026-02-18
**Status:** PASS

---

## Phase Results

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Flipside L1, 4 layers (RAW/Bronze/Silver/Gold), all 4 fact types + genesis transactions + ancillary |
| 1 | Legacy Completeness & Data Gaps | PASS | 4 core models migrated; 57+ legacy models traced — all derivations, no true data gaps |
| 2 | RAW Layer | PASS | No forbidden patterns (no `null::`, `lower()`, `::date as`, `md5`, `concat_ws`) |
| 3 | Bronze Layer | PASS | `additional_chain_metadata` correctly packs `blobs` + `eip7702_delegation_data` on transactions; `null` on blocks/events/traces/genesis |
| 4 | Silver Layer | PASS | Blocks/events/traces deprecated; transactions ACTIVE for genesis UNION (8,893 rows) |
| 5 | Gold Layer | PASS | 24-column transactions, correct `l1_fee` extraction (NULL for L1), 41-column blocks with builder enrichment |
| 6 | Schema.yml | PASS (P2 docs) | Bronze genesis schema.yml has phantom columns; Silver schema.yml has phantom blob/auth columns |
| 7 | Project Config | PASS | Enabled, all 4 fact types, seeds correct |
| 8 | Cross-Chain | N/A | Ethereum IS the Flipside L1 reference — other chains compare to this |

---

## `additional_chain_metadata` Assessment

### Bronze Transactions — `blobs` + `eip7702_delegation_data`

Ethereum L1 packs two domains unique to the Ethereum mainnet:

```sql
object_construct_keep_null(
    'blobs', object_construct_keep_null(
        'blob_versioned_hashes', blob_versioned_hashes,  -- KZG commitment hashes (EIP-4844)
        'max_fee_per_blob_gas', max_fee_per_blob_gas * 1e9,  -- Gwei→Wei conversion
        'blob_gas_used', blob_gas_used,
        'blob_gas_price', blob_gas_price * 1e9  -- Gwei→Wei conversion
    ),
    'eip7702_delegation_data', object_construct_keep_null(
        'authorization_list', authorization_list  -- EOA delegation tuples (EIP-7702)
    )
)
```

Note: No `l1_settlement_data` domain — Ethereum is L1, no L1 fees to track. Gold's `l1_fee` extraction (`additional_chain_metadata:l1_settlement_data:l1_fee::float`) correctly returns NULL.

### Bronze Genesis Transactions — `null::variant`

Correct. Genesis pre-mine allocations (2015-07-29) have no chain-specific metadata.

### Bronze Blocks / Events / Traces — `null::variant`

Correct. EIP-4844 blob fields on blocks (`blob_gas_used`, `excess_blob_gas`) are kept top-level as standard block header fields, not chain-specific metadata.

### Hash Validation

`additional_chain_metadata` is NOT in `source_row_hash`. Hash uses underlying source fields directly: `blob_gas_used`, `blob_gas_price`, `max_fee_per_blob_gas`, `authorization_list` (lines 114-118 of Bronze transactions). Correct — avoids serializing VARIANT.

### Gas Price Gwei→Wei Conversion

Flipside provides all gas-denominated fields in Gwei. Bronze converts to Wei (× 1e9):
- `gas_price`, `effective_gas_price`, `max_fee_per_gas`, `max_priority_fee_per_gas`
- `max_fee_per_blob_gas`, `blob_gas_price` (inside `additional_chain_metadata:blobs`)

---

## Ethereum-Unique Features

### 1. Genesis Transactions (Block 0)

8,893 pre-mine ETH allocations from 2015-07-29, sourced from parquet:

| Layer | Model | Notes |
|-------|-------|-------|
| RAW | `raw_ethereum_genesis_transactions` | View over parquet. 11 columns. Value in Wei. |
| Bronze | `bronze_ethereum_genesis_transactions` | LOWER() addresses, Wei→ETH value conversion, chain metadata cross join. 26 columns (slim — no NULL-padding). |
| Silver | `silver_ethereum_transactions` | UNIONs regular + genesis. Genesis NULL-padded for 12 missing columns (tx_type, input_data, EIP-1559/4844 fields, signature fields). Only on `--full-refresh`. |
| Gold | `gold_ethereum_transactions` | Reads from Silver. Genesis transactions flow through with appropriate NULLs. |

### 2. MEV Builder Enrichment (Blocks)

Bronze blocks LEFT JOIN to `ethereum_builder_tags` seed:
- `builder_name` (default: 'Unknown')
- `builder_censors` (default: 'Non-Censoring')
- `builder_entity` (default: 'Unknown')
- `builder_category` (default: 'Block Proposer')

These are Ethereum-only columns. Gold blocks carries them through (41-column schema).

### 3. Block Burn Computation

`gas_used * base_fee_per_gas` computed at Bronze blocks as `block_burn`. Carried through to Gold.

### 4. Legacy Comparison Tests

Gold blocks and transactions have `compare_to_legacy` tests (disabled by default):
- `gold_ethereum_blocks` vs `fact_ethereum_blocks` (compares miner→builder, hash, tx_count, gas_used, size)
- `gold_ethereum_transactions` vs `fact_ethereum_transactions_v2` (compares tx_hash→transaction_hash, from_address, to_address, value, tx_fee)

Enable with `--vars '{"run_legacy_comparison": true}'`.

### 5. Ancillary Model

`dim_ethereum_contract_addresses` — disabled. Contract discovery from traces using `distinct_contract_addresses` macro. Phase 2 concern.

---

## Silver Layer Status

| Model | Status | Justification |
|-------|--------|---------------|
| Blocks | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Events | Deprecated (`enabled=false`) | Flipside provides `tx_from_address`/`tx_to_address` in RAW; no enrichment needed |
| Traces | Deprecated (`enabled=false`) | Flipside provides tx addresses in RAW; no enrichment needed |
| **Transactions** | **ACTIVE** | UNIONs `bronze_ethereum_transactions` with `bronze_ethereum_genesis_transactions`. Genesis only included on `--full-refresh`. |

Silver transactions correctly:
- Passes through `additional_chain_metadata` from both regular Bronze (with `blobs` + `eip7702` domains) and genesis (NULL)
- Carries `source_row_hash` through without re-computation (no Silver enrichment)
- NULL-pads 12 genesis-missing columns for UNION alignment

---

## Gold Layer — 24-Column Transaction Schema

Verified column set matches expected standard:

```
block_number, block_timestamp, block_date, transaction_hash,
from_address, to_address, origin_function_signature, value,
tx_fee, tx_succeeded, gas_used, effective_gas_price,
transaction_index, chain, artemis_chain_id,
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas, value_precise_raw,
l1_fee,           -- additional_chain_metadata:l1_settlement_data:l1_fee::float (NULL for L1)
input_data,
ingested_at, source_row_hash
```

Gold reads from Silver (not Bronze) to include genesis transactions.

Gold configuration correct:
- `cluster_by=["block_date"]`
- `snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL'`
- `pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')]`

---

## Gold Layer — 41-Column Blocks Schema

Ethereum Gold blocks has the richest schema of any chain:
- Standard EIP block header fields (26 columns)
- `total_difficulty` NULL-padded (not available from Flipside)
- Builder enrichment (4 columns: `builder_name`, `builder_censors`, `builder_entity`, `builder_category`)
- `block_burn` computed metric
- `additional_chain_metadata` (NULL for L1 blocks)
- Chain metadata + pipeline metadata (7 columns)

---

## Legacy Models: Data Gap vs. Derivation Assessment

### Conclusion: No true data gaps. All legacy models are derivations.

Ethereum has the largest legacy model set (~57+ staging models). Every legacy model traces to Flipside sources already captured in Gold.

**Source tracing evidence (representative sample):**

| Legacy Model | Ultimate Source | Nextgen Equivalent |
|--------------|---------------|-------------------|
| `fact_ethereum_transactions` | Flipside `fact_transactions` | `GOLD.ETHEREUM.FACT_TRANSACTIONS` |
| `fact_ethereum_events` | Flipside `fact_event_logs` | `GOLD.ETHEREUM.FACT_EVENTS` |
| `fact_ethereum_genesis_transactions` | Genesis parquet | Included via Silver UNION |
| `fact_ethereum_decoded_events` | `fact_event_logs` + ABI decode | Gold events + ABI decode |
| `fact_ethereum_stablecoin_transfers` | Decoded Transfer events + CoinGecko | Gold events + Transfer decode |
| `fact_ethereum_block_producers_silver` | `fact_blocks` + builder tags | `GOLD.ETHEREUM.FACT_BLOCKS` (builder enrichment) |
| `fact_ethereum_native_token_transfers` | Filtered `fact_traces` (value > 0) | `GOLD.ETHEREUM.FACT_TRACES` |
| `fact_ethereum_da_metrics` | Block blob fields | Gold blocks (blob_gas_used, excess_blob_gas) |
| `fact_ethereum_etf_flows` | Events at ETF contract addresses | Gold events + ETF address filter |

### Dependency chain for metrics parity

```
Gold events/transactions/blocks/traces (COMPLETE)
  └→ Decoded events layer (PLANNED — blocked on unified layer fix)
       ├→ Token/stablecoin/native transfers
       ├→ ETF flows (decoded at ETF addresses)
       ├→ DEX volumes
       └→ P2P transfers
            └→ Analytics/metrics layer
                 ├→ ez_ethereum_metrics
                 ├→ Stablecoin metrics (balances, fees, P2P)
                 ├→ ETH supply estimation
                 ├→ Block producer analytics
                 └→ DA metrics (blob gas already in Gold blocks)
```

The bottleneck is the **decoded events layer**, not the core pipeline.

---

## Issues Found

| Sev | Issue | Details |
|-----|-------|---------|
| P2 (Doc) | Bronze genesis schema.yml had ~16 phantom columns | Schema.yml listed columns moved to Silver UNION alignment plus removed columns (fallback_price, l1_fee, l1_transaction_metadata). **Fixed** — trimmed to actual 26-column output. |
| P2 (Doc) | Silver transactions schema.yml had 6 phantom columns | Listed blob/auth fields now packed inside `additional_chain_metadata`, plus removed `fallback_price`. Missing `additional_chain_metadata` column. **Fixed** — removed phantom columns, added `additional_chain_metadata` + `source_unique_id`. |
| P2 (Info) | No true data gaps | All 57+ legacy models are derivations of data already in Gold. Genesis transactions handled via Silver UNION. Bottleneck for metrics parity is decoded events layer. |

---

## Seeds Validation

| Seed | Status |
|------|--------|
| `chains_seed.csv` | PASS — `ethereum,evm,eip155,1,...,layer-1,...,ethereum` |
| `protocol_contracts_seed.csv` | PASS — 60+ contracts (stablecoins, DeFi, bridges, wrapped tokens) |
| `protocols_seed.csv` | PASS — protocol codes verified present |
| `ethereum_builder_tags.csv` | PASS — MEV builder tags seed present |
| `dbt_project.yml` | PASS — `enabled: true`, `fact_types: [blocks, events, traces, transactions]` |

---

## Verdict

**PASS.** Ethereum is the canonical Flipside L1 reference implementation — the most feature-rich chain in the nextgen pipeline. Clean `additional_chain_metadata` domain packing with `blobs` (EIP-4844) and `eip7702_delegation_data` (EIP-7702) on transactions. Genesis pre-mine transactions (8,893 rows) correctly flow through RAW → Bronze (slim) → Silver (UNION with NULL-padding) → Gold. MEV builder enrichment at Bronze blocks with 4-column lookup from seed. All 4 fact types fully implemented. Only P2 documentation items flagged (schema.yml drift on Bronze genesis and Silver transactions). No data gaps — the 57+ legacy model set is entirely derivable from Gold.
