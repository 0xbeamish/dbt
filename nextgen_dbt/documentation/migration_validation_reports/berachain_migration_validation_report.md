# Berachain — NextGen Migration Validation Report

**Chain:** Berachain (L1, PoL consensus)
**Provider:** Goldsky
**PR:** #3079 (`akhil/nextgen-god-branch`)
**Validated:** 2026-02-18 (re-validated for `additional_chain_metadata` refactor)
**Prior validation:** 2026-02-03 (initial), 2026-02-10 (re-validation), 2026-02-11 (override columns)
**Status:** PASS (validation) · DISABLED (models `enabled: false` — not yet deployed to production)

---

## Phase Results

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Goldsky L1, 4 layers (RAW/Bronze/Silver/Gold), 3 fact types (no traces) |
| 1 | Legacy Completeness & Data Gaps | PASS | 3 core models migrated (blocks new); 5 specialty models traced — all derivations, no true data gaps |
| 2 | RAW Layer | PASS | No forbidden patterns (no `null::`, `lower()`, `::date as`, `md5`) |
| 3 | Bronze Layer | PASS | `additional_chain_metadata` correctly packs `l1_settlement_data` + `blobs` on transactions; `null` on blocks/events |
| 4 | Silver Layer | PASS | Blocks/txns deprecated; events ACTIVE for tx address enrichment (Goldsky limitation) |
| 5 | Gold Layer | PASS | 24-column transactions, correct `l1_fee` extraction, all configs correct |
| 6 | Schema.yml | PASS | Bronze transactions `additional_chain_metadata` column docs added |
| 7 | Project Config | PASS | Enabled, 3 fact types (no traces), seeds correct |
| 8 | Cross-Chain | PASS (P2 info) | Story Goldsky L1 omits `l1_settlement_data` domain — Berachain includes it (more explicit) |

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

Note: Story (the other Goldsky L1 reference) omits `l1_settlement_data` and only packs `blobs`. Both approaches produce correct NULL at Gold extraction. Berachain's is more explicit/defensive.

### Bronze Blocks / Events — `null::variant`

Correct. No chain-specific metadata for these fact types.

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

Gold configuration correct:
- `cluster_by=["block_date"]`
- `snowflake_warehouse='NEXTGEN_BERACHAIN_SMALL'`
- `pre_hook=[dynamic_warehouse_prehook('NEXTGEN_BERACHAIN_SMALL', 'NEXTGEN_BERACHAIN_XL')]`

Gold blocks passes through `additional_chain_metadata` (line 72). Gold events passes through (line 55).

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
| P2 (Doc) | Bronze transactions schema.yml missing `additional_chain_metadata` column docs | Events schema.yml documents it (line 106-107), but transactions — the model that actually packs `l1_settlement_data` + `blobs` domains — had no column-level documentation for this field. **Fixed.** |
| P2 (Info) | Goldsky L1 `l1_settlement_data` packing inconsistency | Berachain packs all 5 L1 fee fields (as NULLs) into `l1_settlement_data`. Story omits the domain entirely. Both produce correct NULL at Gold. Berachain's approach is more defensive. |
| P2 (Info) | No true data gaps | All 5 legacy specialty models are derivations of data already in Gold. No tack-in files, no genesis data. |

---

## Seeds Validation

| Seed | Status |
|------|--------|
| `chains_seed.csv` | PASS — `berachain,evm,eip155,80094,...,layer-1,...,berachain-bera` |
| `protocol_contracts_seed.csv` | PASS — 6 contracts (BGT, WBERA, HONEY, USDC.e, WETH, WBTC) |
| `protocols_seed.csv` | PASS — All 4 protocol codes verified present (`berachain`, `stargate`, `wrapped_eth`, `wbtc`) |
| `dbt_project.yml` | PASS — `enabled: true`, `fact_types: [blocks, events, transactions]` (no traces) |

---

## Prior Validation History

This report supersedes the 2026-02-03/02-10/02-11 validation. Key changes since:
- Override columns (`has_override`, `override_event_type`, `override_decoded_log`) replaced by `additional_chain_metadata` pattern
- Individual L1 fee columns in Bronze replaced by domain-packed VARIANT
- No stale override column references found in current code

---

## Verdict

**PASS.** Clean Goldsky L1 implementation with proper `additional_chain_metadata` domain packing. Berachain goes further than Story (the other Goldsky L1) by explicitly packing `l1_settlement_data` with NULL values for schema consistency — a defensive choice. Silver events correctly enriches with tx addresses via LEFT JOIN (Goldsky limitation). All legacy models are derivations with no true data gaps. Only P2 documentation items flagged.
