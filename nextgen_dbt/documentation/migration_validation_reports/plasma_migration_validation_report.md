# Plasma — NextGen Migration Validation Report

**Chain:** Plasma (L1, chain_id 9745)
**Provider:** Goldsky
**PR:** #3079 (`akhil/nextgen-god-branch`)
**Validated:** 2026-02-18
**Status:** PASS

---

## Phase Results

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Goldsky L1, 4 layers (RAW/Bronze/Silver/Gold), all 4 fact types |
| 1 | Legacy Completeness & Data Gaps | PASS | 4 core models migrated; 23 legacy staging models traced — all derivations, no true data gaps |
| 2 | RAW Layer | PASS | No forbidden patterns (no `null::`, `lower()`, `::date as`, `md5`, `concat_ws`) |
| 3 | Bronze Layer | PASS | `additional_chain_metadata` correctly packs `l1_settlement_data` + `blobs` + `ingestion_metadata` on transactions; `null` on blocks/events/traces |
| 4 | Silver Layer | PASS | Blocks/txns deprecated; events + traces ACTIVE for tx address enrichment (Goldsky limitation) |
| 5 | Gold Layer | PASS | 24-column transactions, correct `l1_fee` extraction, 41-column blocks with default builder values |
| 6 | Schema.yml | PASS | All 4 layers have schema.yml, `additional_chain_metadata` documented with domain details |
| 7 | Project Config | PASS | Enabled, all 4 fact types, seeds correct (`syrup_finance` added to `protocols_seed.csv`) |
| 8 | Cross-Chain | N/A | Plasma IS the canonical Goldsky reference — other Goldsky chains compare to this |

---

## `additional_chain_metadata` Assessment

### Bronze Transactions — `l1_settlement_data` + `blobs` + `ingestion_metadata`

Plasma packs three domains on transactions — the most of any L1 chain. The `l1_settlement_data` values are NULL (Plasma is L1) but packed for Goldsky schema consistency:

```sql
object_construct_keep_null(
    'l1_settlement_data', object_construct_keep_null(
        'l1_fee', ct.l1_fee_converted,              -- Always NULL (L1)
        'l1_gas_used', ct.l1_gas_used_converted,     -- Always NULL (L1)
        'l1_gas_price', ct.l1_gas_price_converted,   -- Always NULL (L1)
        'l1_fee_scalar', ct.l1_fee_scalar_converted, -- Always NULL (L1)
        'l1_blob_base_fee', ct.l1_blob_base_fee_converted  -- Always NULL (L1)
    ),
    'blobs', object_construct_keep_null(
        'max_fee_per_blob_gas', ct.max_fee_per_blob_gas_converted  -- EIP-4844
    ),
    'ingestion_metadata', object_construct_keep_null(
        'filename', ct.filename_snowpipe,              -- Snowpipe source file path
        'load_timestamp_utc', ct.load_timestamp_utc_snowpipe  -- UTC Snowpipe ingestion timestamp
    )
)
```

**Cross-chain note:** The `ingestion_metadata` domain is unique to Plasma — no other validated chain packs Snowpipe metadata into `additional_chain_metadata`. Berachain (the other Goldsky L1 reference) packs `l1_settlement_data` + `blobs` only. Story omits `l1_settlement_data` entirely.

### Bronze Blocks / Events / Traces — `null::variant`

Correct. No chain-specific metadata for these fact types.

### Hash Validation

`additional_chain_metadata` is NOT in `source_row_hash`. Hash uses underlying source fields directly: L1 fee converted values (lines 183-187), `max_fee_per_blob_gas_converted` (line 181), and Snowpipe metadata (lines 188-189). Correct — avoids serializing VARIANT.

**Note:** Snowpipe metadata (`filename_snowpipe`, `load_timestamp_utc_snowpipe`) IS included in the hash. This means re-ingested rows from different files will produce different hashes. This is intentional — Plasma treats Snowpipe re-ingestion as a correctable event.

---

## Goldsky-Specific Patterns

### 1. Timestamp Format

Plasma's Goldsky parquet provides `block_timestamp` as `timestamp_ntz` directly — RAW casts via `::timestamp_ntz` without Unix epoch conversion. This differs from some other Goldsky chains (e.g., Celo traces require `to_timestamp(::number)`). As the canonical Goldsky reference, Plasma's pattern is the standard.

### 2. Gas Prices in Wei

Goldsky provides gas prices already in Wei. No Gwei→Wei conversion needed (unlike Flipside chains which require × 1e9 at Bronze).

### 3. Hex/Decimal String Conversion

Goldsky provides numeric values as hex or decimal strings. Bronze uses `goldsky_hex_to_number` macro consistently for all value conversions (gas, value, nonce, tx_type, L1 fee fields).

### 4. Trace Index Computation

Goldsky provides `trace_id` (compound string) but not `trace_index`. Bronze computes trace_index via ROW_NUMBER:

```sql
row_number() over (
    partition by transaction_hash
    order by coalesce(try_parse_json(identifier), parse_json('[]'))  -- numeric array sort
)::number(19,0) as trace_index
```

RAW uses `trace_id` as unique key; Bronze switches to `[transaction_hash, trace_index]`.

### 5. Phantom Column Removal

Bronze traces comment documents `reward_type` as a phantom column — Goldsky parquet doesn't contain it (confirmed via LATERAL FLATTEN). Removed from `coalesce(trace_type, call_type)` type expression.

### 6. Receipt Contract Address

Goldsky provides `receipt_contract_address` (contract created by tx). This is a Goldsky-only field — Flipside/Dune don't provide it. Plasma carries it through Bronze as a named column.

---

## Silver Layer Status

| Model | Status | Justification |
|-------|--------|---------------|
| Blocks | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Transactions | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| **Events** | **ACTIVE** | Goldsky does NOT provide `tx_from_address`/`tx_to_address` in logs — LEFT JOIN to bronze_transactions required |
| **Traces** | **ACTIVE** | Goldsky does NOT provide `tx_from_address`/`tx_to_address` in traces — LEFT JOIN to bronze_transactions required |

Silver events correctly:
- Passes through `additional_chain_metadata` (line 70: `e.additional_chain_metadata`)
- Chains hash from Bronze: `md5(concat_ws('|', e.source_row_hash, ...enriched fields...))`
- Joins on `transaction_hash` + `block_number` for correctness

Silver traces correctly:
- Passes through `additional_chain_metadata` (line 76: `t.additional_chain_metadata`)
- Chains hash from Bronze: `md5(concat_ws('|', t.source_row_hash, ...enriched fields...))`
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
- `snowflake_warehouse='NEXTGEN_PLASMA_SMALL'`
- `pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PLASMA_SMALL', 'NEXTGEN_PLASMA_XL')]`

---

## Gold Layer — 41-Column Blocks Schema

Gold blocks NULL-pads fields not available from Goldsky for Plasma:
- `mix_hash` — NULL
- `blob_gas_used`, `excess_blob_gas` — NULL
- `total_difficulty` — NULL
- `uncle_blocks` — NULL
- `parent_beacon_block_root`, `withdrawals`, `requests_hash` — NULL

Columns available from Goldsky:
- `withdrawals_root` — carried through from parquet
- `sha3_uncles` — carried through from parquet
- `difficulty`, `nonce` — hex-converted from parquet

Builder enrichment uses defaults (no builder seed for Plasma):
- `builder_name` = 'Unknown'
- `builder_censors` = 'Non-Censoring'
- `builder_entity` = 'Unknown'
- `builder_category` = 'Block Proposer'

`block_burn` = `gas_used * base_fee_per_gas` carried through from Bronze.

---

## Legacy Models: Data Gap vs. Derivation Assessment

### Conclusion: No true data gaps. All 23 legacy models are derivations.

Every legacy staging model for Plasma traces to Goldsky parquet sources already captured in Gold. No genesis, backfill, or pre-launch tack-in data exists.

**Source tracing evidence:**

| Legacy Model | Ultimate Source | Nextgen Equivalent |
|--------------|---------------|-------------------|
| `fact_plasma_events` | Goldsky `raw_plasma_logs_parquet` | `GOLD.PLASMA.FACT_EVENTS` |
| `fact_plasma_transactions` | Goldsky `raw_plasma_transactions_parquet` | `GOLD.PLASMA.FACT_TRANSACTIONS` |
| `fact_plasma_traces` | Goldsky `raw_plasma_traces_parquet` | `GOLD.PLASMA.FACT_TRACES` |
| `fact_plasma_blocks` | Goldsky `raw_plasma_blocks_parquet` | `GOLD.PLASMA.FACT_BLOCKS` |
| `fact_plasma_decoded_events` | `fact_plasma_events` + `dim_events_silver` UDF | Gold events + ABI decode |
| `fact_plasma_token_transfers` | Decoded Transfer events (topic `0xddf252...`) | Gold events + Transfer decode |
| `fact_plasma_native_token_transfers` | Traces + transactions | Gold traces + Gold transactions |
| `fact_plasma_transfers` | Native + token transfers | Gold traces + Gold events |
| `fact_plasma_stablecoin_contracts` | Hardcoded VALUES (4 stablecoins) | `protocol_contracts_seed.csv` (4 contracts migrated) |
| `fact_plasma_stablecoin_transfers` | Token transfers + stablecoin contracts | Gold events + seed |
| `fact_plasma_address_credits` | Traces (value filter) | Gold traces |
| `fact_plasma_address_debits` | Traces (value filter) | Gold traces |
| `fact_plasma_address_balances` | Credits + debits | Gold traces (derived) |
| `fact_plasma_fundamental_metrics` | Transactions + blocks + CoinGecko | Gold txns + Gold blocks + pricing |
| `fact_plasma_supply` | Fundamental metrics + `plasma_supply_unlocks` seed | Gold blocks + seed config |
| `dim_plasma_contract_addresses` | Traces (CREATE/CREATE2 filter) | Gold traces |

### Placement by category

| Category | Models | Where in Nextgen |
|----------|--------|-----------------|
| **Core pipeline** | 4 models | **COMPLETE** — Gold blocks/txns/events/traces |
| **Decoded events** | 1 model | **Unified decoded events** (planned) |
| **Token transfers** | 2 models (ERC-20 + native) | **Decoded events layer** + **Trace-derived** |
| **Stablecoins** | 7 models (contracts, transfers, balances, 3× metrics, P2P) | **Decoded events layer** + **Analytics/metrics** |
| **Address analytics** | 3 models (credits, debits, balances) | **Trace-derived layer** |
| **Metrics** | 3 models (fundamental, supply, intra-day) | **Analytics/metrics layer** |
| **Contract discovery** | 1 model | **Trace-derived layer** |
| **Aggregated transfers** | 1 model | **Trace-derived + decoded events** |
| **Seed** | 1 model (stablecoin contracts) | **`protocol_contracts_seed.csv`** (migrated) |

### Dependency chain for metrics parity

```
Gold events/transactions/blocks/traces (COMPLETE)
  └→ Decoded events layer (PLANNED — blocked on unified layer fix)
       ├→ Token transfers (ERC-20 Transfer filter + CoinGecko prices)
       ├→ Stablecoin transfers (token_transfers + seed contracts)
       │    ├→ Stablecoin balances
       │    ├→ Stablecoin metrics (all, artemis, P2P)
       │    └→ P2P stablecoin transfers
       └→ Fundamental metrics (fee aggregation + CoinGecko prices)
            └→ Supply data (fundamental metrics + unlock schedule seed)

Gold traces (COMPLETE)
  ├→ Native token transfers (value > 0 filter)
  ├→ Address credits/debits/balances
  └→ Contract discovery (CREATE/CREATE2)
```

The bottleneck is the **decoded events layer**, not the core pipeline.

---

## Issues Found

| Sev | Issue | Details |
|-----|-------|---------|
| ~~P1~~ | **Missing protocol in `protocols_seed.csv`** | `syrup_finance` protocol_code appeared in `protocol_contracts_seed.csv` (syrupUSDT on Plasma) but was not defined in `protocols_seed.csv`. **Fixed** — added `syrup_finance` (Maple Finance's permissionless yield product). |
| P2 (Info) | **Unique `ingestion_metadata` domain** | Plasma is the only chain packing Snowpipe metadata (`filename`, `load_timestamp_utc`) into `additional_chain_metadata`. Other Goldsky chains don't include this domain. Not a bug — architectural choice to track re-ingestion. |
| P2 (Info) | **Goldsky timestamp_ntz direct cast** | RAW models cast `block_timestamp::timestamp_ntz` directly (not `to_timestamp(::number)` Unix epoch conversion). Consistent across all 4 fact types. As the Goldsky reference chain, this is the standard pattern. |
| P2 (Info) | **No true data gaps** | All 23 legacy staging models are derivations of data already in Gold. No genesis, no pre-launch tack-in data. Bottleneck for metrics parity is decoded events layer. |
| P2 (Info) | **`reward_type` phantom column** | Bronze traces documents removal of `reward_type` (not in Goldsky parquet, confirmed via LATERAL FLATTEN). Correctly excluded from type coalesce. |
| P2 (Info) | **`receipt_contract_address` Goldsky-only field** | Goldsky provides contract creation address in transaction receipts. Carried through Bronze as named column. Not available from Flipside/Dune. |

---

## Seeds Validation

| Seed | Status |
|------|--------|
| `chains_seed.csv` | PASS — `plasma,evm,eip155,9745,...,layer-1,...,plasma` |
| `protocol_contracts_seed.csv` | PASS — 4 contracts (USDT tether, USDe ethena, syrupUSDT syrup_finance, USDai usdai) |
| `protocols_seed.csv` | PASS — `tether`, `ethena`, `usdai`, `syrup_finance` all verified present |
| `dbt_project.yml` | PASS — `enabled: true`, `fact_types: [blocks, events, traces, transactions]` |

---

## Tests Validation

| Level | Test | Present |
|-------|------|---------|
| RAW | `unique_combination_of_columns` (PK) | All 4 models |
| RAW | `not_null` on block_timestamp, tx_hash | All 4 models |
| Bronze | `equal_rowcount` (vs RAW) | All 4 models |
| Bronze | `timestamp_range_match` (vs RAW) | All 4 models |
| Bronze | `relationships` FK to RAW | Blocks (block_number), Transactions (transaction_hash) |
| Silver | `timestamp_range_match` (vs Bronze) | Events, Traces |
| Silver | `relationships` FK to Bronze txns | Events, Traces (transaction_hash) |
| Gold | `equal_rowcount` (vs upstream) | Blocks/Txns (vs Bronze), Events/Traces (vs Silver) |
| Gold | `compare_to_legacy` | Blocks, Transactions, Events, Traces (disabled by default) |
| Gold Traces | Custom `join_override` | Constructs legacy `trace_id` format for comparison |

---

## Verdict

**PASS.** Plasma is the canonical Goldsky reference implementation — the most fully-featured Goldsky chain in the nextgen pipeline. Clean `additional_chain_metadata` domain packing with three domains: `l1_settlement_data` (defensive NULL for L1), `blobs` (EIP-4844), and `ingestion_metadata` (Snowpipe tracking — unique to Plasma). Silver events and traces correctly enrich with tx addresses via LEFT JOIN (Goldsky limitation). Well-documented phantom column removal (`reward_type`). All 23 legacy staging models are derivations with no true data gaps. Only P2 informational items remain. `syrup_finance` protocol added to `protocols_seed.csv`.
