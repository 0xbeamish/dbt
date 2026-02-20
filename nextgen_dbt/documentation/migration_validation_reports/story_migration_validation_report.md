# Story — NextGen Migration Validation Report

**Chain:** Story (L1, chain_id 1514, native token IP — intellectual property tokenization)
**Provider:** Goldsky
**PR:** #3079 (`akhil/nextgen-god-branch`)
**Validated:** 2026-02-18
**Status:** PASS

---

## Phase Results

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Goldsky L1, 4 layers (RAW/Bronze/Silver/Gold), 3 fact types (blocks, events, transactions — NO traces) |
| 1 | Legacy Completeness & Data Gaps | PASS | 3 core models migrated; 5 staging + 1 projects legacy model traced — all derivations, no true data gaps |
| 2 | RAW Layer | PASS | No forbidden patterns (no `null::`, `lower()`, `::date as`, `md5`, `concat_ws`) |
| 3 | Bronze Layer | PASS | `additional_chain_metadata` packs `blobs` domain on transactions (max_fee_per_blob_gas only); `null` on blocks/events |
| 4 | Silver Layer | PASS | Blocks/txns deprecated; events ACTIVE for tx address enrichment (Goldsky limitation) |
| 5 | Gold Layer | PASS | 24-column transactions, correct `l1_fee` extraction (NULL for L1), 41-column blocks with default builder values |
| 6 | Schema.yml | PASS (P2 docs) | RAW events schema.yml has 2 phantom columns (`filename_snowpipe`, `load_timestamp_utc_snowpipe`) |
| 7 | Project Config | PASS | Enabled, 3 fact types (no traces), seeds correct (`story` protocol present) |
| 8 | Cross-Chain | PASS | Compared to Plasma (Goldsky L1 reference) — leaner `additional_chain_metadata` (no `l1_settlement_data`, no `ingestion_metadata`) |

---

## `additional_chain_metadata` Assessment

### Bronze Transactions — `blobs` only

Story packs one domain on transactions — the leanest of any Goldsky L1 chain:

```sql
object_construct_keep_null(
    'blobs', object_construct_keep_null(
        'max_fee_per_blob_gas', ct.max_fee_per_blob_gas_converted  -- EIP-4844
    )
) as additional_chain_metadata,
```

**Cross-chain note:** Plasma (Goldsky L1 reference) packs THREE domains: `l1_settlement_data` (defensive NULLs), `blobs`, and `ingestion_metadata` (Snowpipe tracking). Berachain (other Goldsky L1) packs TWO: `l1_settlement_data` + `blobs`. Story omits `l1_settlement_data` entirely (no defensive NULL packing) and omits `ingestion_metadata` (no Snowpipe metadata tracking). Both approaches are valid for L1 — Gold's `l1_fee` extraction (`additional_chain_metadata:l1_settlement_data:l1_fee::float`) correctly returns NULL either way.

### Bronze Blocks / Events — `null::variant`

Correct. No chain-specific metadata for these fact types.

### Hash Validation

`additional_chain_metadata` is NOT in `source_row_hash`. Hash uses underlying source fields directly: `max_fee_per_blob_gas_converted` (line 160 of Bronze transactions). Correct — avoids serializing VARIANT.

---

## Goldsky-Specific Patterns

### 1. Timestamp Format

Story's Goldsky parquet provides `block_timestamp` as `timestamp_ntz` directly — RAW casts via `::timestamp_ntz` without Unix epoch conversion. Consistent with Plasma (the canonical Goldsky reference).

### 2. Gas Prices in Wei

Goldsky provides gas prices already in Wei. No Gwei→Wei conversion needed (unlike Flipside chains which require × 1e9 at Bronze).

### 3. Hex/Decimal String Conversion

Goldsky provides numeric values as hex or decimal strings. Bronze uses `goldsky_hex_to_number` macro consistently for all value conversions (gas, value, nonce, tx_type, max_fee_per_blob_gas).

### 4. No Traces

Story has only 3 fact types — blocks, events, transactions. **No traces model exists.** This is reflected in `dbt_project.yml` (`fact_types: ["blocks", "events", "transactions"]`) and the Goldsky source definition (no traces parquet table). The legacy pipeline also has no traces model.

### 5. Receipt Contract Address

Goldsky provides `receipt_contract_address` (contract created by tx). This is a Goldsky-only field — Flipside/Dune don't provide it. Story carries it through Bronze as a named column.

---

## Silver Layer Status

| Model | Status | Justification |
|-------|--------|---------------|
| Blocks | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Transactions | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| **Events** | **ACTIVE** | Goldsky does NOT provide `tx_from_address`/`tx_to_address` in logs — LEFT JOIN to bronze_transactions required |

Silver events correctly:
- Passes through `additional_chain_metadata` (line 70: `e.additional_chain_metadata`)
- Chains hash from Bronze: `md5(concat_ws('|', e.source_row_hash, ...enriched fields...))`
- Joins on `transaction_hash` + `block_number` for correctness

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

Gold reads from Bronze directly (no Silver intermediate).

Gold configuration correct:
- `cluster_by=["block_date"]`
- `snowflake_warehouse='NEXTGEN_STORY_SMALL'`
- `pre_hook=[dynamic_warehouse_prehook('NEXTGEN_STORY_SMALL', 'NEXTGEN_STORY_XL')]`

---

## Gold Layer — 41-Column Blocks Schema

Gold blocks NULL-pads fields not available from Goldsky for Story:
- `mix_hash` — NULL
- `difficulty`, `total_difficulty` — NULL
- `uncle_blocks` — NULL
- `parent_beacon_block_root`, `requests_hash` — NULL

Columns available from Goldsky:
- `blob_gas_used`, `excess_blob_gas` — carried through from parquet (EIP-4844)
- `sha3_uncles` — carried through from parquet
- `withdrawals`, `withdrawals_root` — carried through from parquet
- `nonce` — hex-converted from parquet

Builder enrichment uses defaults (no builder seed for Story):
- `builder_name` = 'Unknown'
- `builder_censors` = 'Non-Censoring'
- `builder_entity` = 'Unknown'
- `builder_category` = 'Block Proposer'

`block_burn` = `gas_used * base_fee_per_gas` carried through from Bronze.

---

## Legacy Models: Data Gap vs. Derivation Assessment

### Conclusion: No true data gaps. All legacy models are derivations.

Every legacy model for Story traces to Goldsky parquet sources already captured in Gold (or external seeds/APIs). No genesis, backfill, or pre-launch tack-in data exists.

**Source tracing evidence:**

| Legacy Model | Ultimate Source | Nextgen Equivalent |
|--------------|---------------|-------------------|
| `fact_story_blocks` | `clean_goldsky_blocks("story")` macro → Goldsky parquet | `GOLD.STORY.FACT_BLOCKS` |
| `fact_story_transactions` | Goldsky `raw_story_transactions_parquet` | `GOLD.STORY.FACT_TRANSACTIONS` |
| `fact_story_fundamental_metrics` | `get_goldsky_chain_fundamental_metrics("story")` + CoinGecko | Gold txns + Gold blocks + pricing |
| `fact_story_issued_supply_and_float` | `fact_story_blocks` + transactions parquet + `story_daily_supply_data` seed + CoinGecko | Gold blocks + Gold txns + seed config |
| `ez_story_metrics` | `fact_story_fundamental_metrics` + `fact_story_issued_supply_and_float` + CoinGecko | Analytics wrapper over above |

### Placement by category

| Category | Models | Where in Nextgen |
|----------|--------|-----------------|
| **Core pipeline** | 2 models (blocks, transactions) | **COMPLETE** — Gold blocks/txns |
| **Fundamental metrics** | 1 model | **Analytics/metrics layer** |
| **Supply/issuance** | 1 model | **Analytics/metrics layer** + **Seed** (`story_daily_supply_data`) |
| **EZ metrics** | 1 model | **Analytics/metrics layer** (wrapper) |

### Dependency chain for metrics parity

```
Gold events/transactions/blocks (COMPLETE)
  +-- Decoded events layer (PLANNED -- blocked on unified layer fix)
       +-- Token transfers (ERC-20 Transfer filter + CoinGecko prices)
       +-- Stablecoin transfers (token_transfers + seed contracts)
  +-- Analytics/metrics layer
       +-- Fundamental metrics (fee aggregation + CoinGecko prices)
            +-- Supply data (emission schedule seed + gas burn + staking burn)
                 +-- ez_story_metrics (all combined)
```

The bottleneck is the **decoded events layer**, not the core pipeline.

### Staking burn precompile

The legacy `fact_story_issued_supply_and_float` queries transactions to `0xcccccc0000000000000000000000000000000001` (staking burn precompile) with specific function signatures. This address is already in `protocol_contracts_seed.csv` as the `story` protocol's burn address. The staking burn calculation is a derivation from Gold transactions.

---

## Issues Found

| Sev | Issue | Details |
|-----|-------|---------|
| P2 (Doc) | **RAW events schema.yml phantom columns** | Schema.yml lists `filename_snowpipe` and `load_timestamp_utc_snowpipe` as columns but RAW events SQL does not extract them from parquet. Cosmetic — does not affect pipeline execution. |
| P2 (Info) | **No traces** | Story has only 3 fact types (blocks, events, transactions). No traces parquet available from Goldsky. Legacy pipeline also has no traces model. `fact_types` correctly reflects this. |
| P2 (Info) | **Lean `blobs`-only domain** | Story packs only `max_fee_per_blob_gas` into `additional_chain_metadata:blobs` on transactions. No `l1_settlement_data` (omitted entirely, unlike Plasma/Berachain which pack defensive NULLs). No `ingestion_metadata` (Plasma-unique). Simplest Goldsky L1 packing. |
| P2 (Info) | **No true data gaps** | All 5 staging + 1 projects legacy models are derivations of data already in Gold. Supply model depends on `story_daily_supply_data` seed (external emission schedule, not on-chain data). Bottleneck for metrics parity is decoded events layer. |

---

## Seeds Validation

| Seed | Status |
|------|--------|
| `chains_seed.csv` | PASS — `story,evm,eip155,1514,...,layer-1,...,story` |
| `protocol_contracts_seed.csv` | PASS — 1 contract (staking burn precompile `0xcccccc...0001`, protocol_code `story`) |
| `protocols_seed.csv` | PASS — `story` verified present |
| `dbt_project.yml` | PASS — `enabled: true`, `fact_types: [blocks, events, transactions]` |

---

## Tests Validation

| Level | Test | Present |
|-------|------|---------|
| RAW | `unique_combination_of_columns` (PK) | All 3 models |
| RAW | `not_null` on block_timestamp, tx_hash | All 3 models |
| Bronze | `equal_rowcount` (vs RAW) | All 3 models |
| Bronze | `timestamp_range_match` (vs RAW) | All 3 models |
| Bronze | `relationships` FK to RAW | Blocks (block_number), Transactions (transaction_hash) |
| Silver | `timestamp_range_match` (vs Bronze) | Events |
| Silver | `relationships` FK to Bronze txns | Events (transaction_hash) |
| Gold | `equal_rowcount` (vs upstream) | Blocks/Txns (vs Bronze), Events (vs Silver) |
| Gold | `compare_to_legacy` | Blocks, Transactions (disabled by default) |

---

## Verdict

**PASS.** Story is a clean Goldsky L1 implementation with the leanest `additional_chain_metadata` of any Goldsky chain — only `blobs` domain with `max_fee_per_blob_gas` on transactions (no defensive `l1_settlement_data` NULLs, no `ingestion_metadata`). Three fact types only (no traces — Goldsky doesn't provide traces parquet for Story). Silver events correctly enriches with tx addresses via LEFT JOIN (Goldsky limitation). All 5 staging + 1 projects legacy models are derivations with no true data gaps. Only P2 informational items remain.
