# Chain Migration Validation Report: Soneium

## Summary
- **Migration Date:** 2026-01-29
- **Validation Date:** 2026-02-10 (re-validated after main merge)
- **Validator:** Claude Code (automated)
- **Status:** PASS (after fixes applied)

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | PASS | 2 core models migrated (events, transactions); blocks/traces unavailable from Goldsky |
| 2. Source Schema | PASS | Goldsky parquet source confirmed |
| 2.5. Medallion Architecture | PASS | Fixed: override columns added to events at all layers |
| 3. Bronze Layer | PASS | Fixed: override columns added; all other transforms correct |
| 4. Silver Layer | PASS | Correct exception pattern - events active for Goldsky tx enrichment |
| 5. Gold Layer | PASS | Config correct; override columns now included |
| 6. Schema.yml | PASS | All layers have schema.yml with override columns documented |
| 7. Project Config | PASS | Fixed: `enabled: true` added to evm_chains variable |
| 8. Chain Seed | PASS | All fields verified via web research |
| 9. Protocol Contracts | PASS | No contracts defined yet (new chain) |
| 10. Functional | SKIPPED | Run after deployment |

## Fixes Applied (2026-02-10)

### 1. Added `enabled: true` in dbt_project.yml
The soneium entry in `evm_chains` was missing `enabled: true`, which would exclude it from unified EVM fact tables.

### 2. Added override columns to bronze_soneium_events.sql
Added `has_override` (FALSE), `override_event_type` (NULL), `override_decoded_log` (NULL) for schema alignment with unified `fact_evm_events`.

### 3. Added override passthrough to silver and gold events
`silver_soneium_events.sql` and `gold_soneium_events.sql` now pass through the override columns from Bronze.

### 4. Updated schema.yml files
Documented override columns at bronze, silver, and gold layers.

## Detailed Phase Results

### Phase 1: Legacy Completeness

**Legacy models (10 files in `models/staging/soneium/`):**

| Category | Count | Status |
|----------|-------|--------|
| Core (transactions, events) | 2 | Migrated to NextGen |
| Bridge | 5 | Not migrated (separate workflow) |
| Metrics | 1 | Not migrated (separate workflow) |
| Decoded events | 1 | Not migrated (separate workflow) |
| Sources | 1 | N/A |

**Note:** Soneium only has transactions and events from Goldsky (no blocks or traces). This is correctly reflected in `fact_types: ["events", "transactions"]`.

### Phase 2: Source Schema

- **Provider:** Goldsky (parquet)
- **Database:** LANDING_DATABASE
- **Schema:** PROD_LANDING
- **Tables:** raw_soneium_transactions_parquet, raw_soneium_logs_parquet

**OP Stack-specific fields in RAW:**
- receipt_l1_fee, receipt_l1_gas_used, receipt_l1_gas_price
- receipt_l1_fee_scalar, receipt_l1_blob_base_fee
- receipt_l1_block_number, receipt_l1_base_fee_scalar, receipt_l1_blob_base_fee_scalar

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
| Override columns (events) | N/A | PASS | Fixed: has_override, override_event_type, override_decoded_log added |

### Phase 3: Bronze Layer

**Unique keys - all correct:**
- transactions: `"transaction_hash"` (string)
- events: `["transaction_hash", "event_index"]` (array)

**Transformations verified:**
- Address normalization: `lower()` on all address columns
- Block date: `block_timestamp::date as block_date`
- Hex conversion: `goldsky_hex_to_number` macro
- Row hashing: `md5(concat_ws(...))` for change detection
- Chain metadata: Cross join to `gold_chains_metadata`
- Topics parsing: Comma-separated string split into array
- L1 fee extraction: `l1_fee` from `receipt_l1_fee`
- L1 metadata JSON: All L1 fields in `l1_transaction_metadata`
- TX fee: `gas_used * effective_gas_price / 1e18`
- TX succeeded: Computed from `receipt_status`

**Notable:** Unlike Linea, Soneium Goldsky includes receipt data, enabling tx_fee and tx_succeeded computation.

### Phase 4: Silver Layer

- **Transactions:** Deprecated (enabled=false) - Gold reads from Bronze directly
- **Events:** ACTIVE - enriches with tx_from_address, tx_to_address via join to bronze_transactions

### Phase 5: Gold Layer

All models correctly configured:
- `materialized="incremental"`, `incremental_strategy="merge"`, `cluster_by=["block_date"]`
- Warehouse: `NEXTGEN_SONEIUM_SMALL` with `dynamic_warehouse_prehook`
- Transactions: Read from Bronze (skip Silver)
- Events: Read from Silver (enrichment required)

### Phase 6: Schema.yml

All schema files present:
- **RAW:** Uniqueness + not_null tests on PKs and block_timestamp
- **Bronze:** equal_rowcount vs RAW + timestamp_range_match + FK + override columns documented
- **Silver:** timestamp_range_match vs Bronze + FK to bronze_transactions + override columns documented
- **Gold:** equal_rowcount vs upstream + override columns documented

### Phase 7: Project Configuration

- **Layer config:** PASS - correct database/schema/materialization per layer
- **evm_chains variable:** PASS - `enabled: true` added

### Phase 8: Chain Seed Verification

| Field | Value | Verified |
|-------|-------|----------|
| chain_id_number | 1868 | [ChainList](https://chainlist.org/chain/1868) |
| native_token_symbol | ETH | [CoinDesk](https://www.coindesk.com/tech/2025/01/13/sony-s-layer-2-blockchain-soneium-goes-live) |
| native_token_decimals | 18 | Confirmed |
| coingecko_id | ethereum | Uses ETH (no native token) |
| chain_type | layer-2 | Confirmed |
| tech_stack | op-stack | [Superchain](https://www.superchain.eco/chains/soneium) |
| da_layer | ethereum | Confirmed |
| settlement_chain_id | 1 | Ethereum mainnet |
| block_explorer_url | https://soneium.blockscout.com | Confirmed |

### Phase 9: Protocol Contracts

No contracts defined yet. Legacy bridge contract `0xeb9bf100225c214Efc3E7C651ebbaDcF85177607` not yet migrated to seed.

## Recommendations

1. **Add protocol contracts** as major protocols deploy on Soneium (USDC, USDT, bridge)
2. **Run test build:** `dbt run --select chains.evm.soneium.goldsky.* --vars '{"test_mode": true}'`
3. **Future:** When Goldsky adds blocks/traces for Soneium, expand fact_types and create corresponding models

## Unmigrated Models (for tracking)

### Bridge
- fact_soneium_bridge_transfers.sql
- fact_soneium_bridge_complete_transfers.sql
- fact_soneium_bridge_flows.sql
- fact_soneium_l1_bridge_transfers.sql
- fact_soneium_l2_bridge_transfers.sql

### Other
- fact_soneium_fundamental_metrics.sql
- fact_soneium_decoded_events.sql

---

*Generated by `/validate-chain-migration soneium`*
