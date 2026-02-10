# Chain Migration Validation Report: Linea

## Summary
- **Migration Date:** 2026-01-29
- **Validation Date:** 2026-02-10 (re-validated after main merge)
- **Validator:** Claude Code (automated)
- **Status:** NEEDS REVIEW - 3 critical issues found

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | PASS | All 4 core models migrated; 18 specialty models tracked |
| 2. Source Schema | PASS | Goldsky parquet source confirmed, all tables accessible |
| **2.5. Medallion Architecture** | **FAIL** | Missing override columns on events (Bronze/Silver/Gold) |
| 3. Bronze Layer | **FAIL** | Override columns missing; all other transforms correct |
| 4. Silver Layer | PASS | Correct exception pattern - events/traces active for Goldsky tx enrichment |
| 5. Gold Layer | PASS (conditional) | Config correct; override columns missing (cascaded from Bronze) |
| 6. Schema.yml | PASS | All 4 layers have schema.yml with proper tests |
| 7. Project Config | **FAIL** | Missing `enabled: true` in evm_chains variable |
| 8. Chain Seed | PASS | All fields verified via web research |
| 9. Protocol Contracts | PASS | 3 stablecoin contracts present (USDC, USDT, mUSD) |
| 10. Functional | SKIPPED | Fix critical issues first |

## Critical Issues Found

### 1. [CRITICAL] Missing `enabled: true` in dbt_project.yml

**Location:** `nextgen_dbt/dbt_project.yml` evm_chains variable

**Current:**
```yaml
- name: "linea"
  model_ref: "gold_linea"
  fact_types: ["blocks", "events", "traces", "transactions"]
```

**Expected:**
```yaml
- name: "linea"
  model_ref: "gold_linea"
  enabled: true
  fact_types: ["blocks", "events", "traces", "transactions"]
```

**Impact:** Linea excluded from unified EVM fact tables (fact_evm_blocks, fact_evm_events, etc.)

### 2. [CRITICAL] Missing override columns in bronze_linea_events.sql

**Location:** `nextgen_dbt/models/chains/evm/linea/goldsky/bronze/bronze_linea_events.sql`

**Missing (should appear after `vm_type` column, before `source_system`):**
```sql
-- Override pattern: Placeholder columns for decoded/enriched data
FALSE as has_override,
NULL::varchar as override_event_type,
NULL::variant as override_decoded_log,
```

**Reference:** `abstract/goldsky/bronze/bronze_abstract_events.sql` lines 75-80

### 3. [CRITICAL] Missing override columns passthrough in Silver and Gold events

**Silver location:** `nextgen_dbt/models/chains/evm/linea/goldsky/silver/silver_linea_events.sql`

Override columns must be passed through in the `events_enriched` CTE (after `vm_type`, before `source_system`):
```sql
-- Override pattern: Passed through from Bronze
e.has_override,
e.override_event_type,
e.override_decoded_log,
```

**Gold location:** `nextgen_dbt/models/chains/evm/linea/goldsky/gold/gold_linea_events.sql`

Override columns must be selected (after `vm_type`, before `source_system`):
```sql
-- Override pattern: Placeholder columns for decoded/enriched data
has_override,
override_event_type,
override_decoded_log,
```

**Impact:** Schema mismatch with unified `fact_evm_events` table; UNION ALL will fail.

## Detailed Phase Results

### Phase 1: Legacy Completeness

**Legacy models (22 files in `models/staging/linea/`):**

| Category | Count | Status |
|----------|-------|--------|
| Core (blocks, txs, events, traces) | 5 | All migrated to NextGen |
| Stablecoin | 8 | Not migrated (separate workflow) |
| Address/Account | 4 | Not migrated (separate workflow) |
| Metrics/Aggregations | 5 | Not migrated (separate workflow) |
| Dimension | 1 | Not migrated |

**Tack-in files:** Only `fact_linea_stablecoin_contracts.sql` (hardcoded initial supply for 3 stablecoins with zero values). No genesis/backfill/historical tack-ins for core models.

### Phase 2: Source Schema

- **Provider:** Goldsky (parquet)
- **Database:** LANDING_DATABASE
- **Schema:** PROD_LANDING
- **Tables:** raw_linea_blocks_parquet, raw_linea_transactions_parquet, raw_linea_logs_parquet, raw_linea_traces_parquet

**Goldsky-specific handling:**
- Unix timestamp conversion: `to_timestamp(parquet_raw:block_timestamp::number)`
- Linea uses `hash` instead of `transaction_hash` in parquet (handled in RAW)

### Phase 2.5: Medallion Architecture

| Rule | RAW | Bronze | Status |
|------|-----|--------|--------|
| No NULL padding in RAW | PASS | N/A | Clean |
| No LOWER() in RAW | PASS | N/A | Clean |
| No column renames in RAW | PASS | N/A | Clean |
| No computed columns in RAW | PASS | N/A | Clean |
| LOWER() on addresses | N/A | PASS | All address columns lowercased |
| block_date computation | N/A | PASS | `block_timestamp::date as block_date` |
| source_row_hash | N/A | PASS | `md5(concat_ws(...))` on all models |
| Chain metadata cross join | N/A | PASS | `gold_chains_metadata` joined |
| Override columns (events) | N/A | **FAIL** | Missing has_override, override_event_type, override_decoded_log |

### Phase 3: Bronze Layer

**Unique keys - all correct:**
- blocks: `"block_number"` (string)
- transactions: `"transaction_hash"` (string)
- events: `["transaction_hash", "event_index"]` (array)
- traces: `["transaction_hash", "trace_index"]` (array)

**Transformations verified:**
- Address normalization: `lower()` on all address columns
- Block date: `block_timestamp::date as block_date`
- Hex conversion: `goldsky_hex_to_number` macro
- Row hashing: `md5(concat_ws(...))` for change detection
- Chain metadata: Cross join to `gold_chains_metadata`
- Topics parsing: Comma-separated string split into array
- block_burn: `gas_used * base_fee_per_gas`

**Goldsky limitations documented:**
- No receipt fields (gas_used, status unavailable)
- tx_fee and tx_succeeded are NULL in Bronze
- No tx addresses in events/traces (enriched via Silver)

### Phase 4: Silver Layer

- **Blocks:** Deprecated (enabled=false) - Gold reads from Bronze directly
- **Transactions:** Deprecated (enabled=false) - Gold reads from Bronze directly
- **Events:** ACTIVE - enriches with tx_from_address, tx_to_address via join to bronze_transactions
- **Traces:** ACTIVE - enriches with tx_from_address, tx_to_address, tx_succeeded via join

**Justification:** Goldsky does not provide tx addresses in logs/traces, requiring Silver enrichment.

### Phase 5: Gold Layer

All models correctly configured:
- `materialized="incremental"`, `incremental_strategy="merge"`, `cluster_by=["block_date"]`
- Warehouse: `NEXTGEN_LINEA_SMALL` with `dynamic_warehouse_prehook`
- Blocks/Transactions: Read from Bronze (skip Silver)
- Events/Traces: Read from Silver (enrichment required)

### Phase 6: Schema.yml

All schema files present:
- **RAW:** Uniqueness + not_null tests on PKs and block_timestamp
- **Bronze:** equal_rowcount vs RAW + timestamp_range_match + FK relationships
- **Silver:** timestamp_range_match vs Bronze + FK to bronze_transactions
- **Gold:** equal_rowcount vs upstream (Bronze for blocks/txs, Silver for events/traces)

### Phase 7: Project Configuration

- **Layer config (dbt_project.yml):** PASS - correct database/schema/materialization per layer
- **evm_chains variable:** **FAIL** - missing `enabled: true`

### Phase 8: Chain Seed Verification

| Field | Value | Verified |
|-------|-------|----------|
| chain_id_number | 59144 | [ChainList](https://chainlist.org/chain/59144) |
| native_token_symbol | ETH | Confirmed |
| native_token_decimals | 18 | Confirmed |
| coingecko_id | linea | [CoinGecko](https://www.coingecko.com/learn/what-is-linea) |
| chain_type | layer-2 | Confirmed |
| tech_stack | zk-rollup | [L2BEAT](https://l2beat.com/scaling/projects/linea) |
| da_layer | ethereum | L2BEAT |
| settlement_chain_id | 1 | Ethereum mainnet |
| block_explorer_url | https://lineascan.build | Confirmed |

### Phase 9: Protocol Contracts

| Protocol | Address | Type | Status |
|----------|---------|------|--------|
| circle (USDC) | 0x176211869ca2b568f2a7d4ee941e073a821ee1ff | token/erc20/stablecoin | Valid |
| tether (USDT) | 0xa219439258ca9da29e9cc4ce5596924745e12b93 | token/erc20/stablecoin | Valid |
| metamask (mUSD) | 0xaca92e438df0b2401ff60da7e4337b687a2435da | token/erc20/stablecoin | Valid |

All protocol_codes verified in protocols_seed.csv.

## Recommendations

1. **Fix 3 critical issues** (override columns at all 3 layers + enabled flag)
2. **Run test build** after fixes: `dbt run --select chains.evm.linea.goldsky.* --vars '{"test_mode": true}'`
3. **Verify UNION ALL compatibility** after build by comparing Gold schema with other chains

## Unmigrated Models (for tracking)

### Stablecoin
- fact_linea_stablecoin_transfers.sql
- fact_linea_stablecoin_contracts.sql (tack-in with initial supply data)
- fact_linea_stablecoin_balances.sql
- fact_linea_stablecoin_metrics_all.sql
- fact_linea_stablecoin_metrics_artemis.sql
- fact_linea_stablecoin_metrics_p2p.sql
- fact_linea_p2p_stablecoin_transfers.sql
- fact_linea_decoded_events.sql

### Address/Account
- fact_linea_address_balances.sql
- fact_linea_address_credits.sql
- fact_linea_address_debits.sql
- fact_linea_rolling_active_addresses.sql

### Metrics/Aggregations
- fact_linea_daa.sql
- fact_linea_daily_dex_volumes.sql
- fact_linea_gas_gas_usd_revenue.sql
- fact_linea_token_transfers.sql
- fact_linea_txns.sql (legacy duplicate)

### Dimension
- dim_linea_contract_addresses.sql

---

*Generated by `/validate-chain-migration linea`*
