# Chain Migration Validation Report: Celo

## Summary
- **Migration Date:** 2026-02-11
- **Validator:** Claude Code (automated)
- **Provider:** Goldsky
- **Status:** NEEDS REVIEW (1 SEVERE issue remaining, 3 issues fixed)

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | ❌ SEVERE | **Missing tack-in transactions + epoch reward events** - data gap vs legacy |
| 2. Source Schema | ✅ | Goldsky parquet sources correctly configured |
| **2.5. Medallion Architecture** | ✅ | RAW clean (no NULL-pad on data cols, no LOWER, no renames); Bronze has all transforms |
| 3. Bronze Layer | ✅ | All required transformations present; override columns on events correct |
| 4. Silver Layer | ✅ | Blocks/txs/traces disabled; events active for tx address enrichment |
| 5. Gold Layer | ✅ | Correct configs, warehouses, cluster_by, pre_hook |
| 6. Schema.yml | ✅ | All 4 schema.yml files present with tests |
| 7. Project Config | ✅ | Chain in dbt_project.yml with enabled=true and all 4 fact_types |
| 8. Chain Seed | ✅ FIXED | Updated chain_type→layer-2, tech_stack→op-stack, settlement_chain_id→1 |
| 9. Protocol Contracts | ✅ FIXED | Added `mento` and `puso` to protocols_seed.csv |
| 10. Functional | ⚠️ | Not executed (requires dbt run) |

## Issues Found

### SEVERE - MISSING TRANSACTION DATA

**1. [SEVERE] Celo is MISSING historical transactions before block 31,056,500 and epoch reward events**

This is a **data completeness gap** between legacy and NextGen that will cause row count mismatches and missing data in production.

**Missing tack-in: Historical transactions (`fact_celo_l1_transactions_31056500`)**
- Goldsky had data quality issues before block 31,056,500 (broken `gas_price`, `fee_currency` fields)
- Legacy fixes this by LEFT JOINing a corrected historical dataset to backfill gas/gas_price values
- **NextGen has NO equivalent** - transactions before block 31,056,500 will have incorrect gas data
- Source `raw_celo_l1_transactions_31056500_parquet` is already defined in `celo_sources.yml` but no RAW/Bronze/Silver models consume it
- The Silver transactions layer is disabled with only a comment noting this gap
- **Impact:** On full refresh, all historical transactions before block 31,056,500 will have wrong gas_price/fee_currency values. This affects tx_fee calculations, gas analytics, and any downstream revenue metrics.

**Missing tack-in: Epoch reward events (`fact_celo_epoch_reward_events`)**
- Celo validators receive epoch rewards as synthetic events that do NOT appear in standard block logs
- Legacy `fact_celo_events` includes these via `UNION ALL` with `fact_celo_epoch_reward_events`
- **NextGen `gold_celo_events` does NOT include epoch rewards at all**
- Source `raw_celo_epoch_rewards` is already defined in `celo_sources.yml` but no models consume it
- **Impact:** NextGen event counts will be LOWER than legacy. Any downstream analytics using Celo events (decoded events, protocol-specific metrics, validator reward tracking) will be incomplete.

**To fix both issues:**
1. Create `raw_celo_l1_transactions_31056500.sql` (RAW layer for historical transactions)
2. Create `bronze_celo_l1_transactions_31056500.sql` (Bronze layer with schema matching `bronze_celo_transactions`)
3. Enable `silver_celo_transactions.sql` with UNION ALL of regular + historical transactions
4. Update `gold_celo_transactions.sql` to read from Silver instead of Bronze
5. Create `raw_celo_epoch_reward_events.sql` (RAW layer for epoch rewards)
6. Create `bronze_celo_epoch_reward_events.sql` (Bronze layer with schema matching `bronze_celo_events`)
7. Add UNION ALL in `silver_celo_events.sql` for epoch reward events
8. Both tack-in sources are already defined in `celo_sources.yml` - just need the model files

### FIXED Issues

2. **[FIXED] Chain seed updated: layer-1 → layer-2, added op-stack, settlement_chain_id=1**
   - Celo completed its OP Stack migration at block 31,056,500 (March 26, 2025)
   - Updated `chain_type` to `layer-2`, `tech_stack` to `op-stack`, `settlement_chain_id` to `1`
   - `da_layer` set to `ethereum` for consistency (Celo actually uses EigenDA - may need team review)
   - Sources: [CoinDesk](https://www.coindesk.com/tech/2025/03/26/celo-migration-to-layer-2-network-is-done), [L2BEAT](https://l2beat.com/scaling/projects/celo)

3. **[FIXED] Added `mento` protocol to protocols_seed.csv**
   - 10 contracts reference `mento` as protocol_code (cUSD, cEUR, cREAL, cKES, cGHS, cJPY, cNGN, cCHF, cGBP, cAUD, cCAD, cZAR)

4. **[FIXED] Added `puso` protocol to protocols_seed.csv**
   - 1 contract references `puso` as protocol_code (PUSO stablecoin)

### LOW Severity

5. **[LOW] Treasury protocol_code is `unknown` instead of `tether`**
   - Address `0x5754284f345afc66a98fbb0a0afe71e0f007b949` is the Tether Treasury
   - Other chains use `tether` for this same address

6. **[LOW] RAW blocks NULL-pads `filename_snowpipe` and `load_timestamp_utc_snowpipe`**
   - These are Snowpipe metadata fields not available in Celo's parquet source
   - Consistent with Plasma reference implementation
   - Technically a RAW layer NULL-pad, but for audit metadata rather than source data columns

## Detailed Phase Analysis

### Phase 1: Legacy Completeness

**Core Models (All Migrated):**
- [x] `fact_celo_blocks.sql` → `raw/bronze/gold_celo_blocks`
- [x] `fact_celo_transactions.sql` → `raw/bronze/gold_celo_transactions`
- [x] `fact_celo_events.sql` → `raw/bronze/silver/gold_celo_events`
- [x] `fact_celo_traces.sql` → `raw/bronze/gold_celo_traces`

**Tack-In Files (Documented, Not Migrated):**
- [ ] `fact_celo_l1_transactions_31056500.sql` - Historical backfill for blocks < 31,056,500
- [ ] `fact_celo_epoch_reward_events.sql` - Synthetic epoch reward events

**Unmigrated Specialty Models (Expected):**
- `fact_celo_stablecoin_transfers.sql`
- `fact_celo_stablecoin_contracts.sql`
- `fact_celo_stablecoin_balances.sql`
- `fact_celo_stablecoin_metrics_all.sql` / `_artemis.sql` / `_p2p.sql`
- `fact_celo_stablecoin_premint_addresses.sql`
- `fact_celo_p2p_stablecoin_transfers.sql`
- `fact_celo_native_token_transfers.sql`
- `fact_celo_token_transfers.sql`
- `fact_celo_transfers.sql`
- `fact_celo_daily_dex_volumes.sql`
- `fact_celo_dau_txns_gas_usd_revenue_avg_txn_fee.sql`
- `fact_celo_decoded_events.sql`
- `fact_celo_address_balances.sql` / `_credits.sql` / `_debits.sql`
- `fact_celo_rolling_active_addresses.sql`
- `dim_celo_contract_addresses.sql`

### Phase 2: Source Schema

- Source: `LANDING_DATABASE.PROD_LANDING` (Goldsky parquet)
- All 4 parquet sources defined in `celo_sources.yml`
- RAW layer extracts all fields from parquet with appropriate type casting

### Phase 2.5: Medallion Architecture

**RAW Layer Compliance:**
- [x] No LOWER() on addresses
- [x] No column renames (source field names preserved)
- [x] No computed columns (block_date, md5, etc.)
- [x] Type casting only (parquet extraction + cast)
- [x] Incremental with dedup (qualify row_number)
- [x] `filename_snowpipe`/`load_timestamp_utc_snowpipe` NULL-padded (audit metadata, not source data)

**Bronze Layer Compliance:**
- [x] LOWER() on all address columns (miner, from_address, to_address, contract_address, transaction_hash)
- [x] `block_date` computed as `block_timestamp::date`
- [x] `source_row_hash` via `md5(concat_ws(...))`
- [x] Chain metadata cross join to `gold_chains_metadata`
- [x] NULL padding with comments for missing fields
- [x] Column renames applied (log_index → event_index, transaction_count → tx_count, etc.)

**Events Override Columns:**
- [x] `has_override = FALSE` (not NULL)
- [x] `override_event_type = NULL::varchar`
- [x] `override_decoded_log = NULL::variant`

### Phase 3: Bronze Layer

**Transformations Verified:**

| Transformation | Blocks | Transactions | Events | Traces |
|----------------|--------|-------------|--------|--------|
| LOWER() on addresses | ✅ miner | ✅ from/to/tx_hash | ✅ contract/tx_hash | ✅ from/to/tx_hash |
| block_date | ✅ | ✅ | ✅ | ✅ |
| source_row_hash | ✅ | ✅ | ✅ | ✅ |
| Chain metadata | ✅ | ✅ | ✅ | ✅ |
| Hex conversion | ✅ goldsky_hex_to_number | ✅ goldsky_hex_to_number | N/A | ✅ goldsky_hex_to_number |
| Override columns | N/A | N/A | ✅ | N/A |

**Celo-Specific Bronze Handling:**
- Transactions: `gateway_fee`, `fee_currency`, `gateway_fee_recipient` packaged into `l1_transaction_metadata` VARIANT
- Traces: `block_timestamp` requires `to_timestamp(number)` conversion (Celo traces use Unix timestamps)
- Events: Topics parsed from comma-separated string to array (Goldsky format)

### Phase 4: Silver Layer

| Model | Status | Reason |
|-------|--------|--------|
| `silver_celo_blocks` | Disabled | No enrichment needed, direct Bronze→Gold |
| `silver_celo_transactions` | Disabled | No tack-in (deferred), direct Bronze→Gold |
| `silver_celo_events` | **Active** | Enriches with `tx_from_address`/`tx_to_address` via transaction join |
| `silver_celo_traces` | Disabled | No enrichment needed, direct Bronze→Gold |

Silver events correctly:
- Joins to `bronze_celo_transactions` on `transaction_hash` + `block_number`
- Uses INNER JOIN (events without matching transactions are dropped)
- Recomputes `source_row_hash` by chaining Bronze hash with new enrichment fields

### Phase 5: Gold Layer

| Config | Blocks | Transactions | Events | Traces |
|--------|--------|-------------|--------|--------|
| materialized | incremental | incremental | incremental | incremental |
| incremental_strategy | merge | merge | merge | merge |
| cluster_by | block_date | block_date | block_date | block_date |
| warehouse | NEXTGEN_CELO_SMALL | NEXTGEN_CELO_SMALL | NEXTGEN_CELO_SMALL | NEXTGEN_CELO_SMALL |
| pre_hook | ✅ dynamic_warehouse | ✅ dynamic_warehouse | ✅ dynamic_warehouse | ✅ dynamic_warehouse |
| reads from | Bronze | Bronze | Silver | Bronze |

### Phase 6: Schema.yml

- [x] `raw/schema.yml` - Tests: unique PK, not_null on PK + block_timestamp
- [x] `bronze/schema.yml` - Tests: equal_rowcount vs RAW, timestamp_range_match, FK relationships
- [x] `silver/schema.yml` - Tests: timestamp_range_match on events, FK to bronze_transactions
- [x] `gold/schema.yml` - Tests: equal_rowcount vs upstream, FK relationships

### Phase 7: Project Configuration

```yaml
- name: "celo"
  model_ref: "gold_celo"
  enabled: true
  fact_types: ["blocks", "events", "traces", "transactions"]
```
- [x] Chain present with correct model_ref
- [x] All 4 fact_types listed
- [x] enabled: true

### Phase 8: Chain Seed

Updated entry (FIXED):
```
celo,evm,eip155,42220,eip155:42220,CELO,18,layer-2,smart-contracts,celo,14,CELO,18,celo,1,op-stack,ethereum,Celo,https://celoscan.io,TRUE,TRUE,FALSE,FALSE,TRUE,claude_migration
```

| Field | Value | Status | Notes |
|-------|-------|--------|-------|
| chain_id_number | 42220 | ✅ | Confirmed via ChainList |
| native_token_symbol | CELO | ✅ | Confirmed via CoinGecko |
| native_token_decimals | 18 | ✅ | Confirmed |
| coingecko_id | celo | ✅ | Confirmed |
| block_explorer_url | https://celoscan.io | ✅ | Primary explorer |
| chain_type | layer-2 | ✅ FIXED | Was `layer-1`, updated (migrated March 2025) |
| tech_stack | op-stack | ✅ FIXED | Was empty, updated |
| settlement_chain_id | 1 | ✅ FIXED | Was empty, updated (Ethereum mainnet) |
| da_layer | ethereum | ⚠️ | Set to `ethereum` for consistency; Celo actually uses EigenDA |

### Phase 9: Protocol Contracts

- [x] All 18 contract addresses verified (lowercase, 42 chars)
- [x] USDC address confirmed via Circle documentation
- [x] cUSD address confirmed via CeloScan
- [x] Full parity with legacy `fact_celo_stablecoin_contracts.sql`
- [x] Treasury address matches legacy premint addresses
- [x] `mento` protocol added to `protocols_seed.csv` (FIXED)
- [x] `puso` protocol added to `protocols_seed.csv` (FIXED)

### Phase 10: Cross-Chain Schema Comparison (vs Plasma Reference)

Key differences vs Plasma (all expected/documented):
- **Blocks:** `sha3_uncles` and `withdrawals_root` NULL-padded (not in Celo parquet)
- **Transactions:** L1 metadata packaged as VARIANT (includes Celo-specific `gateway_fee` fields)
- **Traces:** `block_timestamp` converted from Unix timestamp (Celo-specific)
- **Snowpipe metadata:** NULL-padded (Celo parquet doesn't include these)
- **Column sets:** Otherwise identical to Plasma at Bronze/Gold layers

### Unique Key Consistency

| Table | RAW | Bronze | Gold |
|-------|-----|--------|------|
| blocks | `["block_number"]` | `"block_number"` | `"block_number"` |
| transactions | `["transaction_hash"]` | `"transaction_hash"` | `"transaction_hash"` |
| events | `["transaction_hash", "log_index"]` | `["transaction_hash", "event_index"]` | `["transaction_hash", "event_index"]` |
| traces | `["trace_id"]` | `["transaction_hash", "trace_index"]` | `["transaction_hash", "trace_index"]` |

Note: RAW uses source-native keys (log_index, trace_id); Bronze/Gold use standardized keys (event_index, trace_index). This is correct.

## Recommendations

### SEVERE - Must Resolve (this PR or follow-up)
1. **Create tack-in models for historical transactions + epoch rewards** (see SEVERE issue above for full steps)
   - May be deferred to a sweeping tack-in PR across all chains if agreed upon in review

### Fixed in This PR
2. ~~Add `mento` to `protocols_seed.csv`~~ DONE
3. ~~Add `puso` to `protocols_seed.csv`~~ DONE
4. ~~Update chain seed: `chain_type` → `layer-2`, `tech_stack` → `op-stack`, `settlement_chain_id` → `1`~~ DONE

### Should Fix
5. Decide on `da_layer` value for Celo (EigenDA vs `ethereum` - currently set to `ethereum`)
6. Update treasury `protocol_code` from `unknown` to `tether` for consistency

## Recommended Post-Merge Testing
```bash
cd ~/Projects/dbt/nextgen_dbt && source syncenv
dbt run --select chains.evm.celo.goldsky.* --vars '{"test_mode": true}'
dbt test --select chains.evm.celo.goldsky.*
```
