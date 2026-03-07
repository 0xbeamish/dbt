# Chain Migration Report: Tron

## Summary
- **Chain:** tron
- **Provider:** SonarX (SONARX_TRON.TRON_SHARE — imported data share from Sonarverse)
- **Migration Date:** 2026-02-23
- **Migrated By:** @chris (with Claude)
- **PR:** #3133

## Migration Scope

### Core Models Migrated
| Layer | Models | Status |
|-------|--------|--------|
| RAW | raw_tron_blocks, raw_tron_transactions, raw_tron_token_transfers | Active |
| Bronze | bronze_tron_blocks, bronze_tron_transactions, bronze_tron_token_transfers | Active |
| Silver | silver_tron_blocks (disabled), silver_tron_transactions (disabled), silver_tron_events (active) | Mixed |
| Gold | gold_tron_blocks, gold_tron_transactions, gold_tron_events | Active |

### Architecture Decisions

**No base events table**: SonarX provides no events/logs table for Tron. PROD_LANDING had decoded ERC20 transfer logs but they are stale (stopped Feb 2024). Solution: Token transfers ARE the events — bronze_tron_token_transfers flows through silver_tron_events (which maps to standard events schema with tx address enrichment), then to gold_tron_events.

**Follows Tempo pattern**: Silver events model follows the same architecture as Tempo's silver_tempo_events — LEFT JOIN to transactions for tx addresses, enrichment of decoded event data via additional_chain_metadata.

**Synthetic EVM topics**: For TRC20 transfers, Silver constructs EVM-compatible topics (Transfer event signature + padded addresses). TRC10/TRC721/Internal get NULL topics.

**Nextgen warehouses**: Uses NEXTGEN_TRON_MEDIUM (default) / NEXTGEN_TRON_XL (large operations) via `dynamic_warehouse_prehook`.

**No traces**: Tron does not have EVM-style traces from SonarX.

### Tack-In Files
- [x] None needed (SonarX provides complete data including historical)

### Data Volume (1-day test mode)
| Layer | Model | Row Count |
|-------|-------|-----------|
| RAW | raw_tron_blocks | 52,270 |
| RAW | raw_tron_transactions | 17,527,708 |
| RAW | raw_tron_token_transfers | 4,891,001 |
| Bronze | bronze_tron_blocks | 52,270 |
| Bronze | bronze_tron_transactions | 17,527,708 |
| Bronze | bronze_tron_token_transfers | 4,891,001 |
| Silver | silver_tron_events | 4,891,001 |
| Gold | gold_tron_blocks | 52,270 |
| Gold | gold_tron_transactions | 17,527,708 |
| Gold | gold_tron_events | 4,891,001 |

## Configuration Changes

### chains_seed.csv
- Added entry for `tron` with chain_id `728126428` (eip155), vm_type `evm`, native token TRX (6 decimals)

### dbt_project.yml
- Added `tron/sonarx` config block with RAW/BRONZE/SILVER/GOLD database+schema settings

### evm_chains_config.sql
- Added: `{'name': 'tron', 'model_ref': 'gold_tron', 'enabled': false, 'fact_types': ['blocks', 'events', 'transactions']}`

### protocol_contracts_seed.csv
- Added 5 stablecoin contracts (all tvm/trc20 format):

| Protocol | Chain | Address (T-prefix, lowercase) | Type | Asset Class | Symbol | Decimals |
|----------|-------|-------------------------------|------|-------------|--------|----------|
| circle | tron | tekxitehnzsmse2xqrbj4w32run966rdz8 | token/trc20 | stablecoin | USDC | 6 |
| tether | tron | tr7nhqjekqxgtci8q8zy4pl8otszgjlj6t | token/trc20 | stablecoin | USDT | 6 |
| trueusd | tron | tupmherzl2fhh4svnulabnkloks4gjc1f4 | token/trc20 | stablecoin | TUSD | 18 |
| tron_dao | tron | txdk8mbtrbxeyumnss83cfkpayyt8xwv9hz | token/trc20 | stablecoin | USDD | 18 |
| wlfi | tron | tpfqcbaaamumcsvrcqpaq9qnzkhmuolr6rc | token/trc20 | stablecoin | USD1 | 18 |

**Pre-existing Tron entries** (not added by this migration):
- tether bridge: tt1dyeqxaajkt6uhvyfwuxbxknaxnbudtk (BSC bridge, outbound)
- tether treasury: tkhuvq1okvrucglvqvexfs6dawkv6fqgfs

### protocols_seed.csv
- Added 1 new protocol: `wlfi` (World Liberty Financial) — issuer of USD1 stablecoin
- Note: WLFI already had contracts on BSC and Ethereum but was missing from protocols_seed.csv (pre-existing gap)

## Schema Notes

### SonarX Provider Specifics
- **Imported data share**: SONARX_TRON is from Sonarverse (not a Flipside/Dune/Goldsky pattern)
- **Three source views**: BLOCKS (16 cols), TRANSACTIONS (55 cols), TOKEN_TRANSFERS (24 cols)
- **Dual address format**: SonarX provides both EVM (0x) and Tron (T-prefix) addresses for transactions/transfers
- **Pre-calculated values**: VALUE and FEE already in TRX units (not raw SUN). block_burn (trx_burned) converted to Sun in Bronze for cross-chain consistency.
- **Timestamp**: DATETIME column is timestamp_ntz(3), TIMESTAMP is Unix epoch ms

### NULL-Padded Columns (Tron does not have these EVM concepts)
**Blocks (9 columns):** size, extra_data, logs_bloom, nonce, gas_used, gas_limit, base_fee_per_gas, receipts_root, state_root
**Transactions (10 columns):** tx_type, nonce, gas_price, effective_gas_price, gas_used, gas_limit, cumulative_gas_used, max_fee_per_gas, max_priority_fee_per_gas, receipt_contract_address
**Events:** data (always NULL — decoded data in additional_chain_metadata), event_removed (always false), topics/topic_0-3 (NULL for non-TRC20)

### origin_function_signature and input_data
Tron's `raw_data_hex` is the protobuf-serialized transaction envelope (ref_block_bytes, expiration, contract array, etc.), NOT EVM calldata. For `TriggerSmartContract` transactions, the actual ABI-encoded calldata lives in `parameter_value:data`. Both `origin_function_signature` and `input_data` are sourced from `parameter_value:data` for smart contract calls; NULL for all other transaction types (TransferContract, DelegateResourceContract, etc.).

References:
- [TRON Protocol Transaction Structure](https://developers.tron.network/docs/tron-protocol-transaction)
- [TriggerSmartContract Protobuf](https://github.com/tronprotocol/protocol/blob/master/core/Tron.proto)

### block_burn Units
SonarX provides `trx_burned` in TRX (human-readable). Converted to Sun (1 TRX = 1,000,000 Sun) in Bronze for cross-chain consistency with Ethereum's Wei convention. Tron burns TRX via bandwidth/energy resource fees (not EIP-1559).

References:
- [TRON Resource Model](https://developers.tron.network/docs/resource-model)

### Blocks: Miner uses T-prefix
The blocks `miner` column uses T-prefix format (e.g., `41...`) because SonarX only provides T-prefix for block witness_address. All other address fields use EVM 0x format.

### additional_chain_metadata Domains
**Blocks:** `tron_consensus` (version, witness_signature, is_reorg) + `tron_resources` (bandwidth_consumption, energy_consumption)
**Transactions:** `tron_transaction_data` (contract_type, info_result, info_result_message, fees) + `tron_receipt` + `tron_addresses` (T-prefix addresses)
**Token Transfers (Bronze):** `decoded_event_data` (event_type, decoded_log with from/to/value/symbol/token_address)
**Events (Silver):** Same decoded_event_data, enriched from Bronze token_transfers

## PR Review Fixes (Post-Initial Migration)

The following fixes were applied after automated PR review on #3133. All data format assumptions were validated via direct Snowflake queries against SonarX source data.

### Critical Fixes (Data Correctness)

1. **`origin_function_signature` and `input_data` sourced from wrong field**
   - **Was:** Extracted from `raw_data_hex` (substring of first 10 chars)
   - **Problem:** `raw_data_hex` is a protobuf-serialized transaction envelope, NOT EVM calldata. Confirmed via Snowflake query — values start with `0a02e134` (protobuf header bytes), not function selectors.
   - **Fix:** Now extracted from `parameter_value:data` for `TriggerSmartContract` transactions only. NULL for all other transaction types (TransferContract, DelegateResourceContract, etc.).
   - **Evidence:** `parameter_value:data` contains actual ABI-encoded calldata (e.g., `a9059cbb` = ERC20 `transfer(address,uint256)`)
   - **Affected files:** `bronze_tron_transactions.sql`, `silver_tron_events.sql` (pass-through)

2. **`block_burn` stored in TRX instead of Sun**
   - **Was:** Direct pass-through of `trx_burned` (e.g., 151.33 TRX)
   - **Problem:** Ethereum's `block_burn` is in Wei (smallest unit). Cross-chain consistency requires smallest unit.
   - **Fix:** Multiply by 1e6 to convert TRX → Sun: `(trx_burned * 1e6)::number(38,0)`
   - **Evidence:** Ethereum block_burn = 3,524,149,465,552,476 Wei; Tron `trx_burned` = 151.33 TRX = 151,330,000 Sun
   - **Affected files:** `bronze_tron_blocks.sql`

3. **`source_value` precision loss from float cast**
   - **Was:** `source_value::float` in RAW token transfers
   - **Problem:** SonarX stores as DOUBLE, but values are integers (raw token units). Float64 has ~15-17 significant digits — insufficient for large TRC20 amounts (>2^53).
   - **Fix:** Cast to `number(38,0)` to preserve integer precision
   - **Evidence:** Snowflake query confirmed `typeof(source_value)` = DOUBLE, sample values are integers like 660000.0
   - **Affected files:** `raw_tron_token_transfers.sql`

### Convention Fixes

4. **Warehouse naming: `TRON`/`TRON_LG` → `NEXTGEN_TRON_MEDIUM`/`NEXTGEN_TRON_XL`**
   - All 10 model files updated to use nextgen convention with `dynamic_warehouse_prehook`
   - Warehouses must be created in Snowflake before building

5. **WLFI protocol `x_handle` typo**
   - Was: `worldlabortyfi` → Fixed: `worldlibertyfi`
   - Affected files: `protocols_seed.csv`

6. **Stale column count comment in `gold_tron_events.sql`**
   - Was: "25-column" → Fixed: "27-column" (actual count from `gold_columns('evm', 'events')` macro)

### Test Coverage Additions

7. **Added `equal_rowcount` test to `gold_tron_events`**
   - Compares against `silver_tron_events` to verify no row loss at Gold layer

8. **Added pipeline tests to `silver_tron_events`**
   - `equal_rowcount` vs `bronze_tron_token_transfers`
   - `timestamp_range_match` vs `bronze_tron_token_transfers`
   - Silver was the only active model without pipeline tests

### Documentation Fixes

9. **Added T-prefix miner documentation in `bronze_tron_blocks.sql`**
   - SonarX only provides T-prefix for block `witness_address`
   - Does not cause issues: miner is display-only, not used for joins/lookups

10. **Fixed NULL-padded columns list in migration report**
    - Removed `block_hash` and `transactions_root` which are actually populated from SonarX data

11. **Updated schema.yml descriptions across all tiers**
    - `block_burn` description now documents Sun units
    - `origin_function_signature` description documents `parameter_value:data` source
    - `input_data` description clarifies protobuf vs ABI calldata distinction
    - `source_value` data_type updated to `number(38,0)`

### Items Requiring No Change (Validated)

- **`tx_succeeded` NULL for orphaned transfers** — Consistent with all Goldsky Silver events models. NULL correctly represents "unknown" when transaction not yet ingested.
- **`ingested_at` passes through from Bronze in Silver** — Consistent with all Goldsky Silver events models (Ink, Abstract, Plasma, Unichain).
- **Miner T-prefix address format** — Documented but not changed. SonarX limitation, display-only column.

## Validation Results

| Check | Status |
|-------|--------|
| All layers build (test mode) | PASS |
| UNION ALL compatible (blocks) | PASS |
| UNION ALL compatible (transactions) | PASS |
| UNION ALL compatible (events) | PASS |
| Pipeline tests (35 total) | PASS (35/35) |
| Row counts match across layers | PASS |

## Unmigrated Specialty Models

The following models exist in legacy `models/staging/tron/` but are NOT part of this migration:

### High Priority (stablecoin/bridge workflows)
- fact_tron_stablecoin_contracts.sql
- fact_tron_stablecoin_transfers.sql
- fact_tron_stablecoin_metrics_by_address.sql
- fact_tron_stablecoin_metrics_by_currency.sql
- fact_tron_stablecoin_balances_with_prices.sql
- fact_tron_stablecoin_bridge_addresses.sql
- fact_tron_stablecoin_premint_addresses.sql

### Medium Priority
- fact_tron_token_transfers.sql (TRC20-only filtered view)
- fact_tron_p2p_token_transfers.sql
- fact_tron_erc20_transfer_logs.sql (PROD_LANDING — stale)

### Low Priority / Chain-Specific
- fact_tron_issued_supply_and_float.sql (TRX supply tracking)
- fact_tron_mints_and_burns.sql
- fact_tron_circulating_supply_rolling.sql
- dim_tron_bots.sql
- dim_tron_bot_addresses.sql
- ez_tron_metrics_by_application.sql
- ez_tron_metrics.sql

## Post-Merge Commands

```bash
# After merging, run from ~/dbt/nextgen_dbt:

# PREREQUISITE: Create warehouses in Snowflake (if not already done)
# CREATE WAREHOUSE NEXTGEN_TRON_MEDIUM WITH WAREHOUSE_SIZE='MEDIUM' AUTO_SUSPEND=60 AUTO_RESUME=TRUE INITIALLY_SUSPENDED=TRUE;
# CREATE WAREHOUSE NEXTGEN_TRON_XL WITH WAREHOUSE_SIZE='XLARGE' AUTO_SUSPEND=60 AUTO_RESUME=TRUE INITIALLY_SUSPENDED=TRUE;

# Load seeds
dbt seed --select chains_seed protocol_contracts_seed protocols_seed --full-refresh

# Build dimension tables
dbt run --select +gold_chains_metadata +gold_protocol_contracts +gold_protocols_metadata --full-refresh

# Build chain models (full refresh for initial load)
dbt run --select chains.evm.tron --full-refresh

# Build unified layer (once ready to enable)
# First: set enabled: true in evm_chains_config.sql
# dbt run --select chains.evm.all
```

## Notes

- **SonarX is a unique provider** — not Flipside, Dune, or Goldsky. This is the first chain using SonarX in the nextgen architecture. Future SonarX chains should use this as the reference implementation.
- **TRX has 6 decimals** (not 18 like most EVM chains). SonarX provides values already in TRX units.
- **Energy/Bandwidth model**: Tron uses Energy and Bandwidth for resource management instead of gas. All gas-related fields are NULL-padded.
- **Block production**: ~3-second blocks by Super Representatives (DPoS consensus).
