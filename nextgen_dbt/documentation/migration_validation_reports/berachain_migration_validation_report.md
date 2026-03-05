# Berachain — NextGen Migration Validation Report

**Chain:** Berachain (L1, PoL consensus)
**Provider:** Goldsky
**PR:** #3215 (`feat/enable-berachain`) — enablement PR; models from #3079
**Validated:** 2026-03-05 (final re-validation on latest main, post-merge of #3215 + #3259)
**Prior validation:** 2026-02-03 (initial), 2026-02-10, 2026-02-11, 2026-02-18, 2026-03-04
**Status:** PASS — models `enabled: true` in `dbt_project.yml`; `enabled: false` in `evm_chains_config` (unified model)

---

## Phase Results

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Goldsky L1, 4 layers (RAW/Bronze/Silver/Gold), 3 fact types (no traces) |
| 1 | Legacy Completeness & Data Gaps | PASS | 3 core models migrated (blocks new); 5 specialty models traced — all derivations, no true data gaps |
| 2 | RAW Layer | PASS | No forbidden patterns (no `null::`, `lower()`, `::date as`, `md5`) |
| 3 | Bronze Layer | PASS | `additional_chain_metadata` correctly packs `l1_settlement_data` + `blobs` on transactions; `consensus` + `blobs` on blocks; `null` on events |
| 4 | Silver Layer | PASS | Blocks/txns deprecated; events ACTIVE for tx address enrichment (Goldsky limitation) |
| 5 | Gold Layer | PASS | 24-column transactions via `gold_columns()` macro, `additional_chain_metadata` VARIANT passthrough, all configs correct |
| 6 | Schema.yml | PASS | Bronze transactions `additional_chain_metadata` column docs added |
| 7 | Project Config | PASS | `dbt_project.yml` `enabled: true`, `evm_chains_config` `fact_types: [blocks, events, transactions]`, seeds correct |
| 8 | Cross-Chain | PASS | Story Goldsky L1 pattern matches (both pack `l1_settlement_data` + `blobs` per convention) |

---

## `additional_chain_metadata` Assessment

### Bronze Transactions — `l1_settlement_data` + `blobs`

Berachain packs two domains even though it's an L1 (all L1 fee values are NULL). This is for schema consistency across Goldsky chains:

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
        'max_fee_per_blob_gas', ct.max_fee_per_blob_gas_converted
    )
)
```

Per convention (pack if key exists in parquet), all Goldsky chains now pack `l1_settlement_data` + `blobs`. Story updated to match.

### Bronze Blocks — `consensus` + `blobs`

Correct. Packs `difficulty`, `sha3_uncles`, `withdrawals`, `withdrawals_root` into `consensus` domain, and `blob_gas_used`, `excess_blob_gas` into `blobs` domain.

### Bronze Events — `null::variant`

Correct. No chain-specific metadata for events.

### Hash Validation

`additional_chain_metadata` is NOT in `source_row_hash`. Hash uses underlying L1 fee converted values directly (lines 156-160). Correct — avoids serializing VARIANT.

### Phantom Column Documentation

Bronze transactions comment documents 9 phantom columns removed from RAW: `receipt_contract_address`, `receipt_root_hash`, `blob_versioned_hashes`, `receipt_l1_blob_base_fee_scalar`, `receipt_l1_block_number`, `receipt_l1_base_fee_scalar`, `gateway_fee`, `fee_currency`, `gateway_fee_recipient`.

---

## Silver Layer Status

| Model | Status | Justification |
|-------|--------|---------------|
| Blocks | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Transactions | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| **Events** | **ACTIVE** | Goldsky does NOT provide `tx_from_address`/`tx_to_address` in logs — LEFT JOIN to bronze_transactions required |

Silver events correctly:
- Passes through `additional_chain_metadata` (line 70: `e.additional_chain_metadata`)
- Chains hash from Bronze (line 77: `e.source_row_hash` + enriched fields)
- Joins on `transaction_hash` + `block_number` for correctness

---

## Gold Layer — 24-Column Transaction Schema

Verified column set matches `gold_schema.sql` (`gold_columns('evm', 'transactions')`):

```
block_number, block_timestamp, block_date, transaction_hash,        -- Core (15)
from_address, to_address, origin_function_signature, value,
tx_fee, tx_succeeded, gas_used, effective_gas_price,
transaction_index, chain, artemis_chain_id,
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas,      -- Extended (5)
value_precise_raw,
additional_chain_metadata,   -- VARIANT passthrough (l1_settlement_data + blobs domains)
input_data,                  -- Calldata
ingested_at, source_row_hash -- Operational (2)
```

Consumers access L1 fee via: `additional_chain_metadata:l1_settlement_data:l1_fee::float` (NULL for Berachain L1).

Gold configuration correct:
- `cluster_by=["block_date"]`
- `snowflake_warehouse='NEXTGEN_BERACHAIN_SMALL'`
- `pre_hook=[dynamic_warehouse_prehook('NEXTGEN_BERACHAIN_SMALL', 'NEXTGEN_BERACHAIN_XL')]`

All Gold models use `gold_columns()` macro — blocks (26 cols), events (27 cols), transactions (24 cols). All pass through `additional_chain_metadata` VARIANT.

---

## Legacy Models: Data Gap vs. Derivation Assessment

### Conclusion: No true data gaps. All legacy models are derivations.

Every legacy staging model for Berachain traces to sources already captured in Gold. No genesis, backfill, or pre-launch tack-in data exists — Berachain launched recently enough that Goldsky covers the full history.

**Source tracing evidence:**

| Legacy Model | Ultimate Source | Nextgen Equivalent |
|--------------|---------------|-------------------|
| `fact_berachain_transactions` | Goldsky `raw_berachain_transactions_parquet` | `GOLD.BERACHAIN.FACT_TRANSACTIONS` |
| `fact_berachain_events` | Goldsky `raw_berachain_logs_parquet` | `GOLD.BERACHAIN.FACT_EVENTS` |
| `fact_berachain_decoded_events` | `fact_berachain_events` + `dim_events_silver` UDF | Gold events + ABI decode |
| `fact_berachain_token_transfers` | Decoded Transfer events + CoinGecko prices | Gold events + Transfer decode |
| `fact_berachain_fundamental_metrics` | Transactions + CoinGecko prices | Gold transactions + pricing layer |
| `fact_berachain_daily_dex_volumes` | Dune DEX volumes tables | External source, separate workflow |
| `fact_berachain_supply_data` | Raw blocks parquet + manual seed (`berachain_daily_supply_data`) | Gold blocks (`block_burn`) + seed CSV |

### Placement by category

| Category | Models | Where in Nextgen |
|----------|--------|-----------------|
| **Decoded events** | `fact_berachain_decoded_events` | **Unified decoded events model** (currently disabled) |
| **Token transfers** | `fact_berachain_token_transfers` | **Decoded events layer** — filter Transfer events from Gold |
| **Metrics** | `fact_berachain_fundamental_metrics` | **Analytics/metrics layer** — Gold txns + pricing |
| **DEX volumes** | `fact_berachain_daily_dex_volumes` | **Separate workflow** (Dune external source) |
| **Supply data** | `fact_berachain_supply_data` | **Seed CSV + Gold blocks** (burn calculation available as `block_burn`) |

### Dependency chain for metrics parity

```
Gold events/transactions/blocks (COMPLETE)
  └→ Decoded events layer (PLANNED — blocked on unified layer fix)
       ├→ Token transfers (ERC-20 Transfer filter + CoinGecko prices)
       └→ Fundamental metrics (fee aggregation + CoinGecko prices)
            └→ Analytics/metrics layer
```

The bottleneck is the **decoded events layer**, not the core pipeline.

---

## Issues Found

| Sev | Issue | Details |
|-----|-------|---------|
| ~~P2 (Doc)~~ | ~~Bronze transactions schema.yml missing `additional_chain_metadata` column docs~~ | **Fixed** (2026-02-18). |
| ~~P2 (Info)~~ | ~~Goldsky L1 `l1_settlement_data` packing inconsistency~~ | **Resolved.** Convention established: pack if key exists in parquet. Story updated to match. All Goldsky L1 chains now consistent. |
| P2 (Info) | No true data gaps | All 5 legacy specialty models are derivations of data already in Gold. No tack-in files, no genesis data. |
| P2 (Doc) | Gold transactions column 21 stale in prior report | Listed `l1_fee` but `gold_schema.sql` outputs `additional_chain_metadata` (VARIANT). **Fixed** (2026-03-04). |

---

## Seeds Validation

| Seed | Status |
|------|--------|
| `chains_seed.csv` | PASS — `berachain,evm,eip155,80094,...,layer-1,...,berachain-bera` |
| `protocol_contracts_seed.csv` | PASS — 6 contracts (BGT, WBERA, HONEY, USDC.e, WETH, WBTC) |
| `protocols_seed.csv` | PASS — All 4 protocol codes verified present (`berachain`, `stargate`, `wrapped_eth`, `wbtc`) |
| `dbt_project.yml` | PASS — `+enabled: true` (PR #3215); `evm_chains_config` `fact_types: [blocks, events, transactions]` (no traces) |

---

## Prior Validation History

- 2026-02-03: Initial validation
- 2026-02-10: Re-validation
- 2026-02-11: Override column audit
- 2026-02-18: Re-validated for `additional_chain_metadata` refactor
- 2026-03-04: Re-validated for enablement PR #3215. Fixed Gold column 21 (`l1_fee` → `additional_chain_metadata`). Updated Bronze blocks metadata assessment (packs `consensus` + `blobs`, not null). All Goldsky L1 `l1_settlement_data` inconsistency resolved.
- 2026-03-05: Final re-validation on latest main (post-merge of #3215 + #3259 schema/doc updates). All 8 phases PASS. No changes to model SQL since last validation. Schema.yml fully documented across all layers. Cross-chain comparison with Story confirms consistent `additional_chain_metadata` packing.

---

## Verdict

**PASS.** Clean Goldsky L1 implementation with proper `additional_chain_metadata` domain packing. All Goldsky chains now consistently pack `l1_settlement_data` + `blobs` per convention (pack if key exists in upstream parquet). Silver events correctly enriches with tx addresses via LEFT JOIN (Goldsky limitation). All Gold models use `gold_columns()` macro for schema consistency. All legacy models are derivations with no true data gaps. Ready for Dagster deployment (PR #3215).
