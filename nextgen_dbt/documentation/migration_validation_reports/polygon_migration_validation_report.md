# Chain Migration Validation Report: POLYGON

## Summary
- **Migration Date:** 2026-02-03
- **Last Validated:** 2026-02-09
- **Validator:** Claude Code (automated)
- **Status:** ALL PHASES PASS (12/12)

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | Pass | All 4 core models migrated, no tack-in files found |
| 2. Source Schema | Pass | Sources properly configured for Flipside |
| 3. RAW Layer | Pass | NULL-padded columns moved to Bronze (fixed 2026-02-09) |
| 4. Bronze Layer | Pass | All transformations correct, override columns added (fixed 2026-02-09) |
| 5. Silver Layer | Pass | Correctly deprecated (enabled=false), Gold reads from Bronze |
| 6. Gold Layer | Pass | Override columns added, schema matches Ethereum reference (fixed 2026-02-09) |
| 7. Schema.yml | Pass | Pipeline tests and legacy comparison tests added (fixed 2026-02-09) |
| 8. Project Config | Pass | `enabled: true` and `fact_types` present, duplicate optimism removed (fixed 2026-02-09) |
| 9. Chain Seed | Pass | Chain metadata verified (ID 137, POL, 18 decimals) |
| 10. Protocol Contracts | Pass | All contracts have valid protocol_codes, 4 missing contracts added (fixed 2026-02-09) |
| 11. Functional | Pass | `dbt build --full-refresh` all 21 steps pass (12 models, 8 tests, 0 errors) |
| 12. Migration Report | Pass | Created at documentation/migration_reports/polygon_migration_report.md |

## Issues Found and Resolved

### 1. [FIXED] RAW Layer NULL-Padding Violations
**Date Fixed:** 2026-02-09

Removed 11 NULL-padded columns from RAW layer and moved them to Bronze:
- **raw_polygon_blocks.sql:** Removed 6 NULL columns (blob_gas_used, excess_blob_gas, parent_beacon_block_root, withdrawals, withdrawals_root, requests_hash)
- **raw_polygon_transactions.sql:** Removed 5 NULL columns (blob_versioned_hashes, max_fee_per_blob_gas, blob_gas_used, blob_gas_price, authorization_list)
- **bronze_polygon_blocks.sql:** Added NULL padding with explanatory comments
- **bronze_polygon_transactions.sql:** Added NULL padding with explanatory comments

### 2. [FIXED] Missing Override Columns in Events Pipeline
**Date Fixed:** 2026-02-09

Added `has_override`, `override_event_type`, `override_decoded_log` to:
- bronze_polygon_events.sql (FALSE/NULL placeholders)
- gold_polygon_events.sql (pass-through from Bronze)
- bronze/schema.yml (column definitions)
- gold/schema.yml (column definitions)

### 3. [FIXED] dbt_project.yml Issues
**Date Fixed:** 2026-02-09

- Added `enabled: true` to polygon entry
- Removed duplicate optimism entry (was listed twice)

### 4. [FIXED] Missing Protocol Contracts
**Date Fixed:** 2026-02-09

Added 4 missing contracts to protocol_contracts_seed.csv:
- SBC (0xfdcc3dd6671eab0709a4c0f3f53de9a333d80798) - stablecoin on Polygon
- USDGLO (0x4f604735c1cf31399c6e711d5962b2b3e0225ad3) - stablecoin on Polygon
- WPOL (0x0d500b1d8e8ef31e21c99d1db9a6444d3adf1270) - wrapped native on Polygon
- Polygon PoS Ether Bridge (0x8484ef722627bf18ca5ae6bcf031c23e6e922b30) - bridge on Ethereum

Added 1 new protocol to protocols_seed.csv:
- sbc (Stable Coin / Brale) - fiat-backed stablecoin

### 5. [FIXED] Missing Pipeline Tests
**Date Fixed:** 2026-02-09

Added to bronze/schema.yml:
- `dbt_utils.equal_rowcount` for all 4 Bronze models
- `timestamp_range_match` for all 4 Bronze models

### 6. [FIXED] Missing Legacy Comparison Tests
**Date Fixed:** 2026-02-09

Added to gold/schema.yml:
- `compare_to_legacy` for gold_polygon_blocks (vs fact_polygon_blocks)
- `compare_to_legacy` for gold_polygon_transactions (vs fact_polygon_transactions_v2)
- `compare_to_legacy` for gold_polygon_events (vs fact_polygon_events)

### 7. [FIXED] Ethereum Gold Events Duplicate Columns
**Date Fixed:** 2026-02-09

Removed duplicate `has_override`, `override_event_type`, `override_decoded_log` from gold_ethereum_events.sql (was listed twice in SELECT).

### 8. [FIXED] Missing Migration Report
**Date Fixed:** 2026-02-09

Created documentation/migration_reports/polygon_migration_report.md

## Bronze Layer Transformations

| Transformation | Status | Notes |
|----------------|--------|-------|
| Address normalization | Pass | `LOWER()` applied to all addresses |
| Block date computation | Pass | `block_timestamp::date as block_date` |
| Gas price conversion | Pass | `gas_price * 1e9` (Gwei to Wei) |
| Row hashing | Pass | `md5(concat_ws('|', ...))` on mutable fields |
| Chain metadata | Pass | Cross join to `gold_chains_metadata` |
| Column renaming | Pass | `tx_hash` to `transaction_hash`, etc. |
| NULL padding | Pass | Moved from RAW to Bronze with explanatory comments |
| Override columns | Pass | FALSE/NULL placeholders added to events |

## Gold Layer Configuration

| Setting | blocks | transactions | events | traces |
|---------|--------|--------------|--------|--------|
| materialized | incremental | incremental | incremental | incremental |
| incremental_strategy | merge | merge | merge | merge |
| cluster_by | block_date | block_date | block_date | block_date |
| warehouse | NEXTGEN_POLYGON_SMALL | NEXTGEN_POLYGON_SMALL | NEXTGEN_POLYGON_MEDIUM | NEXTGEN_POLYGON_MEDIUM |
| dynamic_warehouse | XL | XL | 2XL | 2XL |

## Chain Seed Verification

| Field | Value | Verified |
|-------|-------|----------|
| chain | polygon | Pass |
| vm_type | evm | Pass |
| namespace | eip155 | Pass |
| chain_id_number | 137 | Pass (chainlist.org) |
| artemis_chain_id | eip155:137 | Pass |
| native_token_symbol | POL | Pass |
| native_token_decimals | 18 | Pass (coingecko) |
| coingecko_id | polygon-ecosystem-token | Pass |
| block_explorer_url | https://polygonscan.com | Pass |

## Cross-Chain Schema Compatibility

Gold layer schemas verified compatible with Ethereum via column comparison:
- `gold_polygon_blocks` matches `gold_ethereum_blocks` (including builder_*, block_burn, Beacon/blob NULLs)
- `gold_polygon_transactions` matches `gold_ethereum_transactions` (including blob/EIP-7702 NULLs, l1_fee NULLs)
- `gold_polygon_events` matches `gold_ethereum_events` (including override columns)
- `gold_polygon_traces` matches `gold_ethereum_traces`

## Functional Test Results (2026-02-09)

```
dbt build -s models/chains/evm/polygon/ --vars '{"test_mode": true}' --full-refresh
Done. PASS=21 WARN=0 ERROR=0 SKIP=0 TOTAL=21
```

| Layer | blocks | transactions | events | traces |
|-------|--------|--------------|--------|--------|
| RAW | 5s | 17s | 65s | 93s |
| Bronze | 4s | 18s | 82s | 119s |
| Bronze tests | 2x PASS | 2x PASS | 2x PASS | 2x PASS |
| Gold | 5s | 24s | 123s | 183s |

Row counts (1-day test mode):
- Blocks: 7,161 rows
- Transactions: 7,160,581 rows
- Events: 93,545,025 rows
- Traces: 170,483,682 rows

## Post-Merge Testing

```bash
cd ~/Projects/dbt/nextgen_dbt && source syncenv

# Build all layers with test mode
dbt build -s models/chains/evm/polygon/ --vars '{"test_mode": true}'

# Run legacy comparison tests
dbt test -s gold_polygon_blocks --vars '{"run_legacy_comparison": true}'
dbt test -s gold_polygon_transactions --vars '{"run_legacy_comparison": true}'
dbt test -s gold_polygon_events --vars '{"run_legacy_comparison": true}'
```

## Protocol Contracts Summary

| Protocol | Contract | Type | Symbol |
|----------|----------|------|--------|
| circle | 0x3c499c542cef5e3811e1192ce70d8cc03d5c3359 | stablecoin | USDC |
| circle | 0x2791bca1f2de4661ed88a30c99a7a9449aa84174 | stablecoin | USDC |
| dai | 0x8f3cf7ad23cd3cadbd9735aff958023239c6a063 | stablecoin | DAI |
| tether | 0xc2132d05d31c914a87c6611c10748aeb04b58e8f | stablecoin | USDT |
| trueusd | 0x2e1ad108ff1d8c782fcbbb89aad783ac49586756 | stablecoin | TUSD |
| frax | 0x45c32fa6df82ead1e2ef74d17b76547eddfaff89 | stablecoin | FRAX |
| agora | 0x00000000efe302beaa2b3e6e1b18d08d69a9012a | stablecoin | AUSD |
| inverse | 0xbc2b48bc930ddc4e5cfb2e87a45c379aab3aac5c | stablecoin | DOLA |
| curve | 0xc4ce1d6f5d98d65ee25cf85e9f2e9dcfee6cb5d6 | stablecoin | crvUSD |
| abracadabra | 0x49a0400587a7f65072c87c4910449fdcc5c47242 | stablecoin | MIM |
| rupiah_token | 0x554cd6bdd03214b10aafa3e0d4d42de0c5d2937b | stablecoin | IDRT |
| idrx | 0x649a2da7b28e0d54c13d5eff95d3a660652742cc | stablecoin | IDRX |
| brla | 0xe6a537a407488807f0bbeb0038b79004f19dddfb | stablecoin | BRLA |
| blackrock | 0x2893ef551b6dd69f661ac00f11d93e5dc5dc0e99 | stablecoin | BUIDL |
| xsgd | 0xdc3326e71d45186f113a2f448984ca0e8d201995 | stablecoin | XSGD |
| franklin_templeton | 0x408a634b8a8f0de729b48574a3a7ec3fe820b00a | stablecoin | BENJI |
| ondo | 0xba11c5effa33c4d6f8f593cfa394241cfe925811 | stablecoin | OUSG |
| sbc | 0xfdcc3dd6671eab0709a4c0f3f53de9a333d80798 | stablecoin | SBC |
| usdglo | 0x4f604735c1cf31399c6e711d5962b2b3e0225ad3 | stablecoin | USDGLO |
| polygon | 0x0d500b1d8e8ef31e21c99d1db9a6444d3adf1270 | wrapped_native | WPOL |
| polygon | 0x8484ef722627bf18ca5ae6bcf031c23e6e922b30 | bridge | Ether Bridge |
| unknown | 0xa02318f858128c8d2048ef47171249e9b4a0deda | treasury | AUSD premint |
