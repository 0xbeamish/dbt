# Chain Migration Validation Report: Sei

## Summary
- **Migration Date:** 2026-01-29 (initial), 2026-02-03 (re-validation), 2026-02-10 (comprehensive re-validation)
- **Validator:** Claude Code
- **Status:** FAIL - 3 critical issues found

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | ✅ | All 4 core EVM models migrated; Cosmos/IBC out of scope |
| 2. Source Schema | ✅ | Dune source configured correctly (zksync_dune database) |
| **2.5. Medallion Architecture** | ⚠️ | RAW traces has VALUE overflow handling (belongs in Bronze) |
| 3. Bronze Layer | ❌ | **Missing override columns on events** |
| 4. Silver Layer | ✅ | Correctly deprecated (enabled=false) |
| 5. Gold Layer | ❌ | **Missing override columns on events** |
| 6. Schema.yml | ⚠️ | Override columns missing from events schema; minor doc gaps |
| 7. Project Config | ❌ | **Missing chains section AND missing `enabled: true`** |
| 8. Chain Seed | ✅ | Verified in chains_seed.csv (chain_id=1329, SEI, 18 decimals) |
| 9. Protocol Contracts | ✅ | 4 contracts added, all protocol_codes exist |
| 10. Functional | ⚠️ | Not tested (Snowflake credentials required) |

---

## Critical Issues Found

### 1. [CRITICAL] Missing Override Columns on Events (Bronze + Gold)

**Location:** `bronze_sei_events.sql` and `gold_sei_events.sql`

**Issue:** Both files are missing the three required override columns:
- `has_override` (should be `FALSE` in Bronze)
- `override_event_type` (should be `NULL::varchar` in Bronze)
- `override_decoded_log` (should be `NULL::variant` in Bronze)

**Impact:** Breaks UNION ALL compatibility with all other chains' events tables. The unified `fact_evm_events` table requires these columns on every chain.

**Reference:** Kaia bronze_kaia_events.sql correctly includes:
```sql
FALSE as has_override,
NULL::varchar as override_event_type,
NULL::variant as override_decoded_log,
```

**Fix Required:**
1. Add 3 columns to `bronze_sei_events.sql` (after `topic_data`, before chain metadata)
2. Add 3 columns to `gold_sei_events.sql` SELECT list (pass through from Bronze)
3. Add 3 columns to `bronze/schema.yml` and `gold/schema.yml` events model definitions

### 2. [CRITICAL] Missing Sei in dbt_project.yml Chains Section

**Location:** `nextgen_dbt/dbt_project.yml` lines 118-217

**Issue:** The `chains: evm:` section routes models to the correct database/schema. Sei is completely missing from this section. Currently registered chains: ethereum, kaia, abstract, hyperevm, optimism.

**Impact:** Without this config, dbt cannot properly route Sei models to the correct RAW/BRONZE/SILVER/GOLD databases and schemas.

**Fix Required:** Add after the optimism section (before `all:`):
```yaml
        # Sei via Dune
        sei:
          dune:
            raw:
              +database: RAW
              +schema: SEI
              +materialized: view
            bronze:
              +database: BRONZE
              +schema: SEI
              +materialized: incremental
            silver:
              +database: SILVER
              +schema: SEI
              +materialized: incremental
            gold:
              +database: GOLD
              +schema: SEI
              +materialized: incremental
```

### 3. [CRITICAL] Missing `enabled: true` in evm_chains Variable

**Location:** `nextgen_dbt/dbt_project.yml` lines 366-368

**Current:**
```yaml
    - name: "sei"
      model_ref: "gold_sei"
      fact_types: ["blocks", "events", "traces", "transactions"]
```

**Expected:**
```yaml
    - name: "sei"
      model_ref: "gold_sei"
      enabled: true
      fact_types: ["blocks", "events", "traces", "transactions"]
```

**Impact:** Without `enabled: true`, Sei will not be included in the unified EVM fact tables (`fact_evm_blocks`, `fact_evm_events`, etc.).

---

## Medium Issues Found

### 4. [MEDIUM] VALUE Overflow Handling in RAW Traces (Medallion Violation)

**Location:** `raw_sei_traces.sql` line 35

**Issue:** RAW layer contains transformation logic:
```sql
CASE
    WHEN VALUE > 1e38 THEN NULL  -- Overflow: attempted transfer in failed trace
    ELSE VALUE::number(38,0)
END as VALUE
```

**Rule:** RAW layer should only do type casting and incremental filtering. Data quality transformations belong in Bronze.

**Recommendation:** Move this CASE logic to `bronze_sei_traces.sql` and revert RAW to simple `VALUE::number(38,0)`.

### 5. [LOW] Schema.yml Documentation Gaps

Previously identified issues still present:
- Events schema.yml missing override column definitions
- `origin_from_address`/`origin_to_address` documented but SQL produces `tx_from_address`/`tx_to_address`
- `chain` column present in SQL but missing from schema.yml

---

## Validation Details

### Phase 1: Legacy Completeness

**47 legacy files** in `models/staging/sei/` categorized:
- **Core EVM (migrated):** blocks, transactions, events, traces
- **Cosmos/IBC (not migrated, out of scope):** 7 models (IBC transfers, WASM, cosmos tokens)
- **Stablecoin (not migrated):** 7 models
- **Metrics/Analytics (not migrated):** 12 models
- **Balance/Debit (not migrated):** 6 models
- **Other (not migrated):** 15 models

No tack-in files (genesis, backfill) needed for Sei EVM core.

### Phase 2: Source Schema

- **Provider:** Dune Analytics
- **Database:** `zksync_dune` (Snowflake share)
- **Schema:** `sei`
- **Tables:** blocks, transactions, logs, traces

RAW layer verified clean:
- ✅ No `null::` padding in RAW (except traces VALUE overflow - see issue #4)
- ✅ No `LOWER()` calls in RAW
- ✅ Only type casting and incremental filtering

### Phase 2.5: Medallion Architecture

| Rule | RAW | Bronze | Status |
|------|-----|--------|--------|
| Extract all source columns | ✅ | - | Pass |
| Type casting only | ⚠️ | - | VALUE overflow in RAW traces |
| NULL padding | ✅ None | ✅ Present with comments | Pass |
| Column renames | ✅ None | ✅ Applied | Pass |
| LOWER() on addresses | ✅ None | ✅ Applied | Pass |
| block_date | ✅ None | ✅ From Dune BLOCK_DATE | Pass |
| source_row_hash | ✅ None | ✅ md5(concat_ws) | Pass |
| Chain metadata join | ✅ None | ✅ gold_chains_metadata | Pass |
| Override columns (events) | - | ❌ **MISSING** | **FAIL** |

### Phase 3: Bronze Layer

Transformations verified against Kaia (Dune reference):

| Model | LOWER() | block_date | Hash | Metadata | Override | Status |
|-------|---------|------------|------|----------|----------|--------|
| bronze_sei_blocks | ✅ | ✅ | ✅ | ✅ | N/A | Pass |
| bronze_sei_transactions | ✅ | ✅ | ✅ | ✅ | N/A | Pass |
| bronze_sei_events | ✅ | ✅ | ✅ | ✅ | ❌ **MISSING** | **FAIL** |
| bronze_sei_traces | ✅ | ✅ | ✅ | ✅ | N/A | Pass |

### Phase 4: Silver Layer

All 4 Silver models properly deprecated with `enabled: false`. Gold reads directly from Bronze.

### Phase 5: Gold Layer

| Config | Expected | Actual | Status |
|--------|----------|--------|--------|
| materialized | incremental | incremental | ✅ |
| incremental_strategy | merge | merge | ✅ |
| cluster_by | ["block_date"] | ["block_date"] | ✅ |
| snowflake_warehouse | NEXTGEN_SEI_SMALL | NEXTGEN_SEI_SMALL | ✅ |
| pre_hook | dynamic_warehouse_prehook | dynamic_warehouse_prehook | ✅ |
| database | GOLD | GOLD | ✅ |
| schema | SEI | SEI | ✅ |

**Override columns in gold_sei_events.sql:** ❌ MISSING (must pass through from Bronze)

### Phase 6: Schema.yml

All required files present:
- ✅ `raw/schema.yml`
- ✅ `raw/sei_sources.yml`
- ✅ `bronze/schema.yml`
- ✅ `silver/schema.yml`
- ✅ `gold/schema.yml`

### Phase 7: Project Configuration

- ❌ Missing `sei:` in `chains: evm:` section (database/schema routing)
- ❌ Missing `enabled: true` in `evm_chains` variable

### Phase 8: Chain Seed

```csv
sei,evm,eip155,1329,eip155:1329,SEI,18,layer-1,smart-contracts,sei-network,32,SEI,18,sei-network,,,,Sei,https://seitrace.com,TRUE,TRUE,FALSE,FALSE,TRUE,lucaslu
```

| Field | Value | Verified |
|-------|-------|----------|
| chain_id_number | 1329 | ✅ (Sei EVM chain ID) |
| native_token_symbol | SEI | ✅ |
| native_token_decimals | 18 | ✅ |
| coingecko_id | sei-network | ✅ |
| block_explorer_url | https://seitrace.com | ✅ |
| chain_category | layer-1 | ✅ |

### Phase 9: Protocol Contracts

| Protocol | Address | Type | Symbol | Verified |
|----------|---------|------|--------|----------|
| circle | 0xe15fc38f6d8c56af07bbcbe3baf5708a2bf42392 | token/erc20/stablecoin | USDC (6 dec) | ✅ |
| tether | 0x9151434b16b9763660705744891fa906f660ecc5 | token/erc20/stablecoin | USDT (6 dec) | ✅ |
| usda | 0xff12470a969dd362eb6595ffb44c82c959fe9acc | token/erc20/stablecoin | USDa (18 dec) | ✅ |
| unknown | 0x1414e53bb41ad71aa866ea23d57f805e33316d38 | treasury | USDa treasury | ✅ |

All protocol_codes verified in `protocols_seed.csv`: circle ✅, tether ✅, usda ✅, unknown ✅

**Legacy address coverage:**
- ✅ USDC (0xe15f...) - in seed
- ✅ USDT (0x9151...) - in seed
- ✅ USDa (0xff12...) - in seed
- ✅ USDa treasury (0x1414...) - in seed
- ℹ️ Account abstraction entrypoint (0x5FF1...) - system contract, not a protocol contract (acceptable to omit)

### Cross-Chain Schema Comparison (vs Kaia)

| Model | Status | Differences |
|-------|--------|-------------|
| RAW Blocks | ✅ Identical | None |
| RAW Transactions | ⚠️ | Kaia has FEE_PAYER/FEE_PAYER_HEX/PRIORITY_FEE_PER_GAS (Kaia-specific) |
| RAW Events | ✅ Identical | None |
| RAW Traces | ⚠️ | Sei has VALUE overflow handling; TRACE_ADDRESS uses VARIANT cast |
| Bronze Blocks | ✅ Identical | None |
| Bronze Transactions | ✅ Identical | None |
| Bronze Events | ❌ | **Sei missing 3 override columns** |
| Bronze Traces | ✅ Identical | None |
| Gold Blocks | ✅ Identical | None |
| Gold Transactions | ✅ Identical | None |
| Gold Events | ❌ | **Sei missing 3 override columns** |
| Gold Traces | ✅ Identical | None |

---

## Previously Fixed Issues (from earlier validations)

1. ~~**[CRITICAL] Sei not in evm_chains list**~~ - Partially fixed: Sei is listed but missing `enabled: true`
2. ~~**[MEDIUM] Missing protocol: usda**~~ - Fixed: `usda` protocol exists in `protocols_seed.csv`

---

## Unmigrated Specialty Models (for tracking)

### Stablecoin
- [ ] fact_sei_stablecoin_transfers.sql
- [ ] fact_sei_stablecoin_contracts.sql
- [ ] fact_sei_stablecoin_balances.sql
- [ ] fact_sei_stablecoin_metrics_*.sql
- [ ] fact_sei_stablecoin_premint_addresses.sql

### P2P
- [ ] fact_sei_p2p_stablecoin_transfers.sql

### Cosmos/IBC (not EVM)
- [ ] fact_sei_cosmos_token_transfers.sql
- [ ] fact_sei_ibc_transfer_packets.sql
- [ ] fact_sei_ibc_transfers_in.sql
- [ ] fact_sei_ibc_transfers_out.sql
- [ ] fact_sei_message_events.sql
- [ ] fact_sei_wasm_decoded_transfers.sql
- [ ] fact_sei_token_transfers.sql

### Metrics/Analytics
- [ ] fact_sei_daa_txns_gas_gas_usd_revenue.sql
- [ ] fact_sei_fundamental_data.sql
- [ ] fact_sei_daily_dex_volumes.sql
- [ ] fact_sei_supply_data.sql
- [ ] fact_sei_emissions.sql

### User Tracking
- [ ] fact_sei_daily_users.sql
- [ ] fact_sei_new_users.sql
- [ ] fact_sei_real_users.sql
- [ ] fact_sei_real_user_counts.sql
- [ ] fact_sei_rolling_active_addresses.sql
- [ ] fact_sei_evm_rolling_active_addresses.sql

### EVM-Specific
- [ ] fact_sei_evm_transactions_v2.sql
- [ ] fact_sei_evm_native_transfers.sql
- [ ] fact_sei_evm_token_transfers.sql
- [ ] fact_sei_evm_fundamental_metrics_silver.sql
- [ ] fact_sei_evm_avg_block_time_silver.sql

### Other
- [ ] fact_sei_address_balances*.sql
- [ ] fact_sei_address_credit*.sql
- [ ] fact_sei_address_debit*.sql
- [ ] fact_sei_contracts.sql
- [ ] fact_sei_decoded_events.sql
- [ ] fact_sei_events.sql
- [ ] fact_sei_transactions_v2.sql
- [ ] fact_sei_avg_block_time_silver.sql
- [ ] fact_sei_token_contracts.sql
- [ ] dim_sei_contract_addresses.sql
- [ ] dim_sei_current_balances.sql

---

## Required Fixes (Priority Order)

### Fix 1: Add override columns to events (CRITICAL)

**bronze_sei_events.sql** - Add after `topic_data` computation, before chain metadata:
```sql
-- Override pattern: Placeholder columns for decoded/enriched data
-- Used downstream in fact_evm_decoded_events to bypass UDF when override is present
FALSE as has_override,
NULL::varchar as override_event_type,
NULL::variant as override_decoded_log,
```

**gold_sei_events.sql** - Add to SELECT list:
```sql
has_override,
override_event_type,
override_decoded_log,
```

**schema.yml** (bronze + gold events) - Add column definitions.

### Fix 2: Add Sei to dbt_project.yml chains section (CRITICAL)

Add `sei:` entry under `chains: evm:` with RAW/BRONZE/SILVER/GOLD database/schema routing.

### Fix 3: Add `enabled: true` to evm_chains (CRITICAL)

Add `enabled: true` to the Sei entry in the `evm_chains` variable.

### Fix 4: Move VALUE overflow to Bronze (MEDIUM)

Move the `CASE WHEN VALUE > 1e38` logic from `raw_sei_traces.sql` to `bronze_sei_traces.sql`.

---

## Conclusion

The Sei migration has all 4 core models (blocks, transactions, events, traces) implemented across RAW/Bronze/Gold layers. However, **3 critical issues** prevent production readiness:

1. Events models missing override columns (breaks cross-chain UNION ALL)
2. Missing chains section in dbt_project.yml (breaks database routing)
3. Missing `enabled: true` (excludes from unified fact tables)

Once these fixes are applied, the migration will be production-ready.
