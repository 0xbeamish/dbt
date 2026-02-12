# Chain Migration Validation Report: Ink

## Summary
- **Migration Date:** 2026-02-11
- **Validator:** @chrisrogers
- **Status:** PASS

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | ✅ | 3 core models (tx, events, decoded_events), 8 specialty models inventoried, no tack-ins |
| 2. Source Schema | ✅ | Goldsky parquet sources verified (raw_ink_transactions_parquet, raw_ink_logs_parquet) |
| 2.5. Medallion Architecture | ✅ | RAW has no NULL padding/transforms; Bronze has all required transforms |
| 3. Bronze Layer | ✅ | All 10 checks pass; columns identical to Unichain reference |
| 4. Silver Layer | ✅ | Events active (tx enrichment join); transactions deprecated |
| 5. Gold Layer | ✅ | Events from Silver, transactions from Bronze; cluster_by block_date; NEXTGEN_INK warehouses |
| 6. Schema.yml | ✅ | All 4 layers have schema.yml with tests and override column docs |
| 7. Project Config | ✅ | Model paths + evm_chains entry with fact_types ["events", "transactions"] |
| 8. Chain Seed | ✅ | chain_id 57073, ETH native token, OP Stack L2, settlement on Ethereum |
| 9. Protocol Contracts | ✅ | 5 addresses surfaced from legacy; documented for specialty model migration |
| 10. Functional | ⚠️ | dbt compile passes (7 models discovered); runtime build pending warehouse creation |

## Detailed Validation

### Phase 1: Legacy Completeness

**Core models in legacy:**
- `fact_ink_transactions.sql` — Goldsky parquet source
- `fact_ink_events.sql` — Uses `clean_goldsky_events_v2('ink')` macro
- `fact_ink_decoded_events.sql` — Uses `decode_artemis_events("ink")` macro

**No blocks or traces in legacy** — Goldsky source only provides transactions and logs for Ink.

**Tack-in files:** None found. Ink launched December 2024 — chain is "pure."

**Specialty models (not migrated):** See Phase 9 below.

### Phase 2: Source Schema

| Source Table | Status |
|-------------|--------|
| `LANDING_DATABASE.PROD_LANDING.raw_ink_transactions_parquet` | Referenced in legacy `__ink__sources_.yml` |
| `LANDING_DATABASE.PROD_LANDING.raw_ink_logs_parquet` | Referenced in legacy `__ink__sources_.yml` |

### Phase 2.5: Medallion Architecture

**RAW Layer — No Violations:**
| Forbidden Pattern | Status |
|-------------------|--------|
| NULL padding (`null::`) | ✅ None found |
| LOWER() | ✅ None found |
| Column renames | ✅ Source names preserved |
| Computed columns (::date, *1e9, md5) | ✅ None found |
| block_date | ✅ Not computed in RAW |
| Joins | ✅ Single source only |

**RAW Layer — Required Patterns:**
| Required Pattern | Status |
|------------------|--------|
| Type casting (parquet_raw:col::type) | ✅ All columns cast |
| Incremental filtering | ✅ build_date_cte_filter |
| Deduplication | ✅ qualify row_number |
| Audit timestamps | ✅ ingested_at, updated_at |

### Phase 3: Bronze Layer

All 10 required transformation checks pass:

| Check | Transactions | Events |
|-------|-------------|--------|
| Address normalization (LOWER) | ✅ | ✅ |
| block_date computation | ✅ | ✅ |
| Chain metadata cross join | ✅ | ✅ |
| source_row_hash (md5) | ✅ | ✅ |
| Override columns (events only) | N/A | ✅ FALSE/NULL/NULL |
| goldsky_hex_to_number | ✅ | N/A |
| L1 fee handling | ✅ l1_fee + object_construct | N/A |
| Signature NULL padding | ✅ y_parity, access_list, etc. | N/A |
| Value conversions (/1e18) | ✅ | N/A |
| origin_function_signature | ✅ substring(input,1,10) | ✅ NULL |

**Column comparison vs Unichain:** IDENTICAL for both transactions and events.

### Phase 4: Silver Layer

| Model | Status | Notes |
|-------|--------|-------|
| silver_ink_events | ✅ Active | INNER JOIN to bronze_transactions for tx_from/tx_to; hash recomputed |
| silver_ink_transactions | ✅ Deprecated | enabled=false; Gold reads from Bronze directly |

### Phase 5: Gold Layer

| Model | Source | Clustering | Warehouse |
|-------|--------|-----------|-----------|
| gold_ink_events | silver_ink_events | block_date | NEXTGEN_INK_SMALL/XL |
| gold_ink_transactions | bronze_ink_transactions | block_date | NEXTGEN_INK_SMALL/XL |

### Phase 6: Schema.yml

| Layer | File Exists | Tests Defined | Override Docs |
|-------|------------|---------------|---------------|
| RAW | ✅ | unique_combination + not_null | N/A |
| Bronze | ✅ | equal_rowcount + timestamp_range_match + FK | ✅ |
| Silver | ✅ | timestamp_range_match + FK to bronze_tx | ✅ |
| Gold | ✅ | equal_rowcount + compare_to_legacy (disabled) + FK | ✅ |

### Phase 6.5: Testing Parity (Cross-Chain Comparison)

Compared Ink schema.yml tests against all Goldsky reference chains: Unichain, Abstract, Plasma, Soneium, Berachain.

**Full parity with Unichain (closest OP Stack Goldsky reference):**

| Layer | Test | Ink | Unichain | Parity |
|-------|------|-----|----------|--------|
| RAW | `unique_combination_of_columns` | ✅ tx + events | ✅ tx + events | MATCH |
| RAW | `not_null` (tx_hash, block_timestamp) | ✅ both models | ✅ both models | MATCH |
| BRONZE | `equal_rowcount` vs RAW | ✅ both models | ✅ both models | MATCH |
| BRONZE | `timestamp_range_match` vs RAW | ✅ both models | ✅ both models | MATCH |
| BRONZE | `relationships` FK tx→raw | ✅ tx_hash | ✅ tx_hash | MATCH |
| SILVER | `timestamp_range_match` vs Bronze | ✅ events | ✅ events | MATCH |
| SILVER | `relationships` FK events→bronze_tx | ✅ tx_hash | ✅ tx_hash | MATCH |
| GOLD | `equal_rowcount` vs upstream | ✅ both models | ✅ both models | MATCH |
| GOLD | `compare_to_legacy` | ✅ both models | ✅ both models | MATCH |
| GOLD | `relationships` FK tx→upstream | ✅ tx_hash | ✅ tx_hash | MATCH |
| ALL | Override columns (events) | ✅ Bronze/Silver/Gold | ✅ Bronze/Silver/Gold | MATCH |

**Ink exceeds reference** in column documentation — full `description` + `data_type` on every column across all 4 layers (other Goldsky chains have minimal column docs).

### Phase 7: Project Config

- **dbt_project.yml model paths:** ✅ RAW/BRONZE/SILVER/GOLD with INK schema
- **evm_chains entry:** ✅ `name: "ink"`, `model_ref: "gold_ink"`, `fact_types: ["events", "transactions"]`

### Phase 8: Chain Seed

| Field | Value | Verified |
|-------|-------|----------|
| chain | ink | ✅ |
| vm_type | evm | ✅ |
| chain_id_number | 57073 | ✅ (Chainlist, official docs) |
| native_token_symbol | ETH | ✅ |
| native_token_decimals | 18 | ✅ |
| chain_type | layer-2 | ✅ |
| coingecko_id | ethereum | ✅ (gas token) |
| settlement_chain_id | 1 | ✅ (Ethereum L1) |
| tech_stack | op-stack | ✅ (Optimism Superchain) |
| da_layer | ethereum | ✅ (EIP-4844 blobs) |
| block_explorer_url | https://explorer.inkonchain.com | ✅ |

### Phase 9: Protocol Contracts

No contracts added to seed for core migration. Discovered addresses documented for specialty model migration:

| Address | Type | Protocol | Protocol Exists in Seed |
|---------|------|----------|------------------------|
| `0x88ff1e5b602916615391f55854588efcbb7663f0` | Bridge (Superchain L1) | optimism | ✅ |
| `0x2816cf15f6d2a220e789aa011d5ee4eb6c47feba` | DeFi (Lending Pool) | tydro | ❌ Must add |
| `0x4f221e5c0b7103f7e3291e10097de6d9e3bfc02d` | DeFi (Data Provider) | tydro | ❌ Must add |
| `0x1cb6de532588fca4a21b7209de7c456af8434a65` | Token (USDT0) | tether | ✅ |
| `0x0200c29006150606b650577bbe7b6248f58470c1` | Bridge (OFT Proxy) | tether | ✅ |

### Phase 10: Functional

| Check | Status |
|-------|--------|
| dbt compile | ✅ No errors |
| Models discovered (dbt ls) | ✅ 7 models found |
| dbt run (test mode) | ⚠️ Pending warehouse creation (NEXTGEN_INK_SMALL, NEXTGEN_INK_XL) |
| Row count comparison | ⚠️ Pending build |
| UNION ALL compatibility | ⚠️ Pending build |

## Unmigrated Specialty Models

### Bridge (requires bridge workflow)
- `fact_ink_bridge_transfers.sql`
- `fact_ink_l1_bridge_transfers.sql`
- `fact_ink_l2_bridge_transfers.sql`
- `fact_ink_bridge_complete_transfers.sql`
- `fact_ink_bridge_flows.sql`

### Token/DeFi (requires token workflow)
- `fact_ink_token_transfers.sql`
- `fact_ink_decoded_events.sql`

### Metrics (requires metrics workflow)
- `fact_ink_fundamental_metrics.sql`
- `fact_ink_daily_dex_volumes.sql`

### Protocol-Specific (other staging folders)
- Tydro lending models (3 files)
- USDT0 LayerZero OFT models (2 files)

## Recommendations

1. **Create warehouses** `NEXTGEN_INK_SMALL` and `NEXTGEN_INK_XL` before running builds
2. **Add `tydro` protocol** to `protocols_seed.csv` before migrating Tydro specialty models
3. Run `dbt run --select chains.evm.ink --vars '{"test_mode": true}'` after warehouse creation to validate end-to-end
4. Run legacy comparison tests after build: `dbt test -s gold_ink_transactions gold_ink_events --vars '{"run_legacy_comparison": true}'`
