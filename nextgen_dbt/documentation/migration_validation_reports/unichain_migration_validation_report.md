# Chain Migration Validation Report: Unichain

## Summary
- **Migration Date:** 2026-02-10
- **Validator:** @chrisrogers (via Claude Code)
- **Status:** PASS (2 issues found and fixed)

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | PASS | 2 core models migrated (txns + events), 9 specialty models inventoried |
| 2. Source Schema | PASS | Sources match legacy, RAW matches Soneium reference |
| **2.5. Medallion Architecture** | PASS | RAW clean (no NULL-padding/LOWER/transforms), Bronze has all required transforms |
| 3. Bronze Layer | PASS | All transformations verified, override=FALSE, schema matches Soneium |
| 4. Silver Layer | PASS | Transactions disabled, events active with tx join enrichment |
| 5. Gold Layer | PASS | Correct upstream refs (txns from Bronze, events from Silver) |
| 6. Schema.yml | PASS | All 4 files present with standard tests + compare_to_legacy |
| 7. Project Config | PASS | dbt_project.yml correct, fact_types: [events, transactions] |
| 8. Chain Seed | PASS | All 24 fields verified via web research, consistent with OP Stack L2s |
| 9. Protocol Contracts | PASS (after fix) | 2 issues found and corrected (see below) |
| 10. Functional | N/A | Compilation verified; full build pending warehouse creation |

## Issues Found and Fixed

### 1. [WARNING -> FIXED] Misleading bridge contract description
- **Contract:** `0x81014f44b0a345033bb2b3b21c7a1a308b35feea`
- **Issue:** Description said "L1 Bridge Portal (OptimismPortal)" but Etherscan and L2BEAT confirm this is the **L1StandardBridge**, not the OptimismPortal
- **Fix:** Updated description to "Unichain L1 Standard Bridge on Ethereum" and contract_label to `unichain_l1_standard_bridge`
- **Note:** The actual OptimismPortal is `0x0bd48f6B86a26D3a217d0Fa6FfE2B491B956A7a2` (not added to seed as it's not needed for core migration)

### 2. [FAIL -> FIXED] Misclassified contract
- **Contract:** `0x2f12d621a16e2d3285929c9996f478508951dfe4`
- **Issue:** Labeled as `infrastructure, batch_submitter` but L2BEAT and Unichain docs identify this as the **DisputeGameFactory**
- **Fix:** Updated contract_subtype to `dispute_game_factory`, description to "Unichain DisputeGameFactory on Ethereum", label to `unichain_dispute_game_factory`

### 3. [FIX] Pre-existing protocols_seed.csv bug
- **Row:** `sbc` (Stable Coin) -- pre-existing from polygon_migration
- **Issue:** Row had 25 columns instead of 24 (extra empty comma between website_url and source_system)
- **Fix:** Removed extra comma

## Validation Details

### Phase 1: Legacy Completeness

**Legacy models at `models/staging/unichain/`:**

| File | Category | Migrated? |
|------|----------|-----------|
| fact_unichain_transactions.sql | Core | YES |
| fact_unichain_events.sql | Core | YES |
| fact_unichain_decoded_events.sql | Specialty | No (separate workflow) |
| fact_unichain_fundamental_metrics.sql | Specialty | No |
| fact_unichain_daily_dex_volumes.sql | Specialty | No |
| fact_unichain_bridge_transfers.sql | Specialty | No |
| fact_unichain_bridge_complete_transfers.sql | Specialty | No |
| fact_unichain_bridge_flows.sql | Specialty | No |
| fact_unichain_l1_bridge_transfers.sql | Specialty | No |
| fact_unichain_l2_bridge_transfers.sql | Specialty | No |
| fact_unichain_token_transfers.sql | Specialty | No |

No tack-in files found (no genesis/backfill/historical patterns).

### Phase 2.5: Medallion Architecture

| Rule | RAW | Bronze |
|------|-----|--------|
| NULL padding | Not found (PASS) | Present with comments (PASS) |
| LOWER() | Not found (PASS) | Present on addresses (PASS) |
| block_date computation | Not found (PASS) | Present (PASS) |
| md5 hashing | Not found (PASS) | Present (PASS) |
| Chain metadata join | Not found (PASS) | Present (PASS) |
| Override columns (events) | N/A | has_override=FALSE (PASS) |

### Phase 3: Cross-Chain Schema Comparison

Bronze transactions: **42/42 columns match Soneium** exactly
Bronze events: **24/24 columns match Soneium** exactly

### Phase 8: Chain Seed Verification

All fields verified via web research:
- Chain ID 130 confirmed (ChainList, Unichain docs)
- ETH native token, 18 decimals
- OP Stack tech_stack, Ethereum DA layer
- Settlement chain ID 1 (Ethereum)
- Block explorer: https://uniscan.xyz
- Consistent with Soneium, Worldchain, and Optimism entries

### Phase 9: Protocol Contracts (After Fixes)

| Address | Type | Subtype | Verified? |
|---------|------|---------|-----------|
| `0x8101...feea` | bridge | canonical | PASS (L1StandardBridge) |
| `0xff00...0130` | infrastructure | batch_submitter | PASS (standard OP Stack batcher) |
| `0x2f12...dfe4` | infrastructure | dispute_game_factory | PASS (DisputeGameFactory) |

All 3 addresses verified on Etherscan and match legacy hardcoded addresses.

## Recommendations

1. Create Snowflake warehouses before first build: `NEXTGEN_UNICHAIN_SMALL` and `NEXTGEN_UNICHAIN_XL`
2. Run `dbt seed --select chains_seed protocol_contracts_seed protocols_seed --full-refresh` after fixing the seed issues
3. Consider adding the OptimismPortal contract (`0x0bd48f6B86a26D3a217d0Fa6FfE2B491B956A7a2`) in a future update

## Unmigrated Models (for tracking)

### High Priority (bridge workflow)
- fact_unichain_bridge_transfers.sql
- fact_unichain_bridge_complete_transfers.sql
- fact_unichain_bridge_flows.sql
- fact_unichain_l1_bridge_transfers.sql
- fact_unichain_l2_bridge_transfers.sql

### Medium Priority
- fact_unichain_token_transfers.sql
- fact_unichain_decoded_events.sql

### Analytics / Metrics
- fact_unichain_daily_dex_volumes.sql
- fact_unichain_fundamental_metrics.sql
