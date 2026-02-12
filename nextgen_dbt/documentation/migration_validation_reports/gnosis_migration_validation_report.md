# Chain Migration Validation Report: Gnosis

## Summary
- **Migration Date:** 2026-02-11
- **Validator:** Claude Code (automated)
- **Provider:** Flipside
- **Status:** NEEDS REVIEW - 2 critical issues, 1 moderate issue

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | ✅ | All core models identified; no tack-ins needed |
| 2. Source Schema | ✅ | Flipside OSS source properly configured |
| **2.5. Medallion Architecture** | ❌ | RAW has NULL-padding (blocks: 6 cols, txns: 5 cols) - must move to Bronze |
| 3. Bronze Layer | ❌ | Events missing override columns (has_override, override_event_type, override_decoded_log) |
| 4. Silver Layer | ✅ | Properly disabled (enabled=false) |
| 5. Gold Layer | ❌ | Events missing override columns (cascading from Bronze) |
| 6. Schema.yml | ❌ | Gold events schema.yml missing override column documentation |
| 7. Project Config | ✅ | dbt_project.yml correct with all 4 fact_types |
| 8. Chain Seed | ✅ | chain_id=100, XDAI, 18 decimals - verified via web |
| 9. Protocol Contracts | ❌ | 0/5 documented contracts added to seed; gnosispay protocol missing |
| 10. Functional | ⚠️ | Not run (blocked by issues above) |

## Critical Issues

### Issue 1: RAW Layer NULL-Padding (CRITICAL)

**Location:** `raw_gnosis_blocks.sql` lines 42-43, 53-55, 57; `raw_gnosis_transactions.sql` lines 52-55, 59

RAW layer has NULL-padding for columns that don't exist in Gnosis's Flipside source. Per medallion architecture rules, NULL-padding is FORBIDDEN in RAW and must be in Bronze.

**RAW Blocks - 6 NULL-padded columns:**
- `blob_gas_used` (EIP-4844)
- `excess_blob_gas` (EIP-4844)
- `parent_beacon_block_root` (Beacon Chain)
- `withdrawals` (Beacon Chain)
- `withdrawals_root` (Beacon Chain)
- `requests_hash` (EIP-7685/Prague)

**RAW Transactions - 5 NULL-padded columns:**
- `blob_versioned_hashes` (EIP-4844)
- `max_fee_per_blob_gas` (EIP-4844)
- `blob_gas_used` (EIP-4844)
- `blob_gas_price` (EIP-4844)
- `authorization_list` (EIP-7702)

**Fix:** Remove these columns from RAW. Add NULL-padding in Bronze layer with explanatory comments.

**Reference:** Ethereum RAW (`raw_ethereum_blocks.sql`) reads all columns directly from source without NULL-padding because Ethereum's source has them. Gnosis's source doesn't, so they should be omitted from RAW and NULL-padded in Bronze.

### Issue 2: Missing Override Columns on Events (CRITICAL)

**Location:** `bronze_gnosis_events.sql`, `gold_gnosis_events.sql`

The following columns are REQUIRED on ALL events models but are completely missing:
- `has_override` (should be `FALSE`)
- `override_event_type` (should be `NULL::varchar`)
- `override_decoded_log` (should be `NULL::variant`)

**Verified against:**
- Ethereum Bronze events (lines 74-76): Has all three columns ✅
- Celo Bronze events (lines 78-80): Has all three columns ✅
- Gnosis Bronze events: MISSING ❌

**Impact:** UNION ALL with other chains' events will fail due to schema mismatch. Downstream `fact_evm_events` unified layer will break.

**Fix:**
1. Add to `bronze_gnosis_events.sql` after line 66 (after topic_data):
   ```sql
   FALSE as has_override,
   NULL::varchar as override_event_type,
   NULL::variant as override_decoded_log,
   ```
2. Add to `gold_gnosis_events.sql` after line 43 (after tx_to_address):
   ```sql
   has_override,
   override_event_type,
   override_decoded_log,
   ```
3. Add column documentation to bronze and gold `schema.yml` files.

## Moderate Issues

### Issue 3: Protocol Contracts Not Added to Seeds

**Location:** `protocol_contracts_seed.csv`, `protocols_seed.csv`

The `GNOSIS_CONTRACT_ADDRESSES.md` documents 5 contracts that need to be added, but none have been committed to the seed files:

| Contract | Address | Type |
|----------|---------|------|
| EURe (New) | `0x420ca0f9b9b604ce0fd9c18ef134c705e5fa3430` | stablecoin |
| EURe (Old) | `0xcb444e90d8198415266c6a2724b7900fb12fc56e` | stablecoin |
| GBPe | `0x5cb9073902f2035222b9749f8fb0c9bfe5527108` | stablecoin |
| Gnosis Pay Aggregator | `0x4822521e6135cd2599199c83ea35179229a172ee` | router |
| Gnosis Pay Sales | `0x3d4fd6a1a7a1382ae1d62c3dd7247254a0236847` | treasury |

Additionally, `gnosispay` protocol is missing from `protocols_seed.csv`.

**Note:** These are Gnosis Pay contracts from legacy `models/staging/gnosispay/`. Research needed on issuer (likely Monerium for EURe/GBPe). This may be deferred as a separate task.

## Correct Implementations

### RAW Layer (Events + Traces)
- ✅ `raw_gnosis_events.sql` - No NULL-padding, pure type casting
- ✅ `raw_gnosis_traces.sql` - No NULL-padding, pure type casting

### Bronze Layer
- ✅ LOWER() on all address columns (blocks: miner; events: contract_address, tx addresses; traces: from/to; transactions: from/to)
- ✅ `block_date` computed from `block_timestamp::date` in all models
- ✅ Chain metadata cross join to `gold_chains_metadata` in all models
- ✅ MD5 hash (`source_row_hash`) computed in all models
- ✅ Gas price conversion (Gwei → Wei, `* 1e9`) in transactions
- ✅ `block_burn` computed in blocks (`gas_used * base_fee_per_gas`)
- ✅ `topic_data` computed in events (concat of topic_1/2/3)
- ✅ `value_precise_raw` VARCHAR→NUMERIC conversion in traces

### Silver Layer
- ✅ All 4 models properly disabled (`enabled=false`)
- ✅ Clear deprecation comments explaining Bronze→Gold direct path
- ✅ Schema.yml documents disabled state

### Gold Layer
- ✅ All models: `materialized="incremental"`, `incremental_strategy="merge"`
- ✅ All models: `cluster_by=["block_date"]`
- ✅ All models: `NEXTGEN_GNOSIS_SMALL` warehouse with dynamic scaling to `NEXTGEN_GNOSIS_XL`
- ✅ All models: `database="GOLD"`, `schema="GNOSIS"`
- ✅ Unique keys correct: blocks=`block_number`, txns=`transaction_hash`, events=`["transaction_hash","event_index"]`, traces=`["transaction_hash","trace_index"]`
- ✅ Business logic flags (is_gas_fee, is_native_transfer_from_tx) correctly deferred to unified layer
- ✅ Legacy comparison test on blocks model

### Configuration
- ✅ `dbt_project.yml`: Gnosis enabled with `fact_types: ["blocks", "events", "traces", "transactions"]`
- ✅ Sources: `GNOSIS_FLIPSIDE_OSS` → `gnosis_flipside_oss.core`
- ✅ Database/schema paths: RAW.GNOSIS, BRONZE.GNOSIS, SILVER.GNOSIS, GOLD.GNOSIS

### Chain Seed
- ✅ chain_id: 100 (verified: [ChainList](https://github.com/ethereum-lists/chains/blob/master/_data/chains/eip155-100.json))
- ✅ native_token: XDAI, 18 decimals (verified: [Gnosis Docs](https://docs.gnosischain.com/about/tokens/xdai))
- ✅ coingecko_id: xdai
- ✅ block_explorer: https://gnosisscan.io
- ✅ Layer: layer-1

### Schema Documentation
- ✅ All 4 layers have schema.yml files
- ✅ Standard columns documented with consistent descriptions
- ✅ Chain-specific notes (xDAI in value descriptions, L1 NULL fields)

## Legacy Model Inventory

### Migrated (Core → NextGen):
- ✅ `fact_gnosis_blocks.sql` → RAW/Bronze/Gold blocks pipeline

### Not Migrated (Specialty - Separate Workflow):
- `fact_gnosis_daa_txns_gas_gas_usd.sql` - Daily metrics view (will be replaced by unified layer)
- `fact_gnosis_rolling_active_addresses.sql` - Rolling metrics (will be replaced by unified layer)
- `fact_gnosis_daily_dex_volumes.sql` - DEX volumes via Dune macro
- `fact_gnosis_hourly_prices.sql` - Hourly prices via Dune

### No Tack-In Files:
- No genesis/backfill/historical patterns found in legacy Gnosis models

## Recommendations

1. **Fix RAW NULL-padding** (Critical): Remove NULL-padded columns from `raw_gnosis_blocks.sql` and `raw_gnosis_transactions.sql`. Add them as NULL-padded columns in the corresponding Bronze models with explanatory comments.

2. **Add override columns** (Critical): Add `has_override`, `override_event_type`, `override_decoded_log` to `bronze_gnosis_events.sql` and `gold_gnosis_events.sql`. Update both bronze and gold `schema.yml` files.

3. **Add protocol contracts** (Moderate): Research EURe/GBPe issuer, add `gnosispay` to protocols_seed, add all 5 contracts to protocol_contracts_seed. Can be deferred to separate PR.

4. **Run functional tests** after fixing issues 1-2:
   ```bash
   cd ~/Projects/dbt/nextgen_dbt && source syncenv
   dbt run --select chains.evm.gnosis.flipside.* --vars '{"test_mode": true}'
   dbt test --select chains.evm.gnosis.flipside.*
   ```
