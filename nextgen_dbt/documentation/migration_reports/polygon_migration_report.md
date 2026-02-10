# Chain Migration Report: POLYGON

## Summary
- **Chain:** polygon
- **Provider:** Flipside
- **Migration Date:** 2026-02-09
- **Migrated By:** @chris
- **PR:** #2939

## Migration Scope

### Core Models Migrated
| Layer | Models |
|-------|--------|
| RAW | raw_polygon_blocks, raw_polygon_transactions, raw_polygon_events, raw_polygon_traces |
| Bronze | bronze_polygon_blocks, bronze_polygon_transactions, bronze_polygon_events, bronze_polygon_traces |
| Silver | Deprecated (enabled=false) - Gold reads directly from Bronze |
| Gold | gold_polygon_blocks, gold_polygon_transactions, gold_polygon_events, gold_polygon_traces |

### Tack-In Files
- [x] None needed (chain is "pure" - no genesis transactions, backfills, or historical corrections)

### Silver Layer Decision
Silver layer was deprecated for Polygon because:
- No genesis transactions requiring UNION (unlike Ethereum)
- Flipside provides tx addresses in events RAW (no enrichment join needed)
- Pass-through layer eliminated for efficiency
- Gold reads directly from Bronze

## Configuration Changes

### chains_seed.csv
- Added entry for `polygon` with chain_id `137` (eip155:137)
- Native token: POL, 18 decimals
- CoinGecko ID: polygon-ecosystem-token

### dbt_project.yml
- Added `polygon` to `evm_chains` variable with `enabled: true`
- fact_types: blocks, events, traces, transactions

### protocol_contracts_seed.csv
- Added 21 contracts:
  - 19 stablecoins (USDC x2, USDT, DAI, TUSD, FRAX, AUSD, DOLA, crvUSD, MIM, IDRT, IDRX, BRLA, BUIDL, XSGD, BENJI, OUSG, SBC, USDGLO)
  - 1 wrapped native token (WPOL)
  - 1 bridge contract (Polygon PoS Ether Bridge on Ethereum)
  - 1 treasury address (AUSD premint)

### protocols_seed.csv
- Added 7 new protocols: rupiah_token, brla, xsgd, ondo, inverse, sbc
- Existing protocols used: circle, dai, tether, trueusd, frax, agora, curve, abracadabra, idrx, blackrock, franklin_templeton, usdglo, polygon

## Schema Notes

### NULL-Padded Columns (added in Bronze, not in source)
**Blocks:**
- `blob_gas_used`, `excess_blob_gas` - EIP-4844 not supported on Polygon
- `parent_beacon_block_root`, `withdrawals`, `withdrawals_root` - No Beacon Chain
- `requests_hash` - No Prague upgrade

**Transactions:**
- `blob_versioned_hashes`, `max_fee_per_blob_gas`, `blob_gas_used`, `blob_gas_price` - EIP-4844 not supported
- `authorization_list` - EIP-7702 not supported
- `fallback_price` - No genesis transactions
- `l1_fee`, `l1_transaction_metadata` - Polygon is L1

**Events:**
- Override columns (`has_override`, `override_event_type`, `override_decoded_log`) set to FALSE/NULL placeholders

### Provider-Specific Transformations
- Gas price: Converted from Gwei to Wei (* 1e9) for gas_price, effective_gas_price, max_fee_per_gas, max_priority_fee_per_gas
- Addresses: Normalized to lowercase in Bronze
- Column renames: tx_hash -> transaction_hash, tx_position -> transaction_index, origin_from_address -> tx_from_address, origin_to_address -> tx_to_address, trace_address -> identifier
- Block date: Computed from block_timestamp in Bronze
- Builder enrichment: Hardcoded defaults (no MEV builders on Polygon)

## Validation Results

| Check | Status |
|-------|--------|
| All layers build | Pending (dry run review) |
| UNION ALL compatible | Fixed (override columns added) |
| Row counts reasonable | Pending |
| Protocol codes verified | All 21 contracts have valid protocol_codes |
| Pipeline tests configured | Added (equal_rowcount, timestamp_range_match) |
| Legacy comparison tests | Added (blocks, transactions, events) |

## Unmigrated Specialty Models

The following models exist in legacy but are NOT part of this core migration:

### High Priority (stablecoin/bridge workflows)
- fact_polygon_stablecoin_transfers.sql
- fact_polygon_stablecoin_balances.sql
- fact_polygon_stablecoin_metrics_all.sql
- fact_polygon_stablecoin_metrics_p2p.sql
- fact_polygon_stablecoin_metrics_artemis.sql
- fact_polygon_stablecoin_fees.sql
- fact_polygon_stablecoin_contracts.sql
- fact_polygon_stablecoin_premint_addresses.sql
- fact_polygon_pos_bridge_transfers.sql
- fact_polygon_pos_bridge_flows.sql
- fact_polygon_pos_bridge_bridge_volume.sql
- fact_polygon_pos_bridge_bridge_daa.sql

### Medium Priority
- fact_polygon_p2p_token_transfers.sql
- fact_polygon_p2p_token_transfers_silver.sql
- fact_polygon_p2p_stablecoin_transfers.sql
- fact_polygon_p2p_native_transfers.sql
- fact_polygon_p2p_transfer_volume.sql
- fact_polygon_address_balances_by_token.sql
- fact_polygon_address_credit_by_token.sql
- fact_polygon_address_debit_by_token.sql
- fact_polygon_daily_balances.sql
- fact_polygon_decoded_events.sql

### Low Priority / Chain-Specific
- fact_polygon_supply.sql (complex MATIC/POL supply tracking)
- fact_polygon_token_incentives.sql (validator rewards)
- fact_polygon_contracts.sql (weekly contract deployment)
- fact_polygon_daily_dex_volumes.sql (Dune-based)
- fact_polygon_nft_trading_volume.sql
- fact_polygon_rolling_active_addresses.sql
- fact_polygon_daily_sleep.sql
- fact_polygon_migration_contract.sql (MATIC to POL migration)
- dim_polygon_current_balances.sql
- dim_polygon_contract_addresses.sql

## Post-Merge Commands

```bash
# After merging, run from ~/dbt/nextgen_dbt:

# Load seeds
dbt seed --select chains_seed protocol_contracts_seed protocols_seed

# Build dimension tables
dbt run --select +gold_chains_metadata +gold_protocol_contracts +gold_protocols_metadata

# Build chain models (full refresh for initial load)
dbt run --select chains.evm.polygon --full-refresh

# Build unified layer
dbt run --select chains.evm.all
```

## Notes

- Polygon uses chain-specific warehouses: NEXTGEN_POLYGON_SMALL, NEXTGEN_POLYGON_MEDIUM, NEXTGEN_POLYGON_XL, NEXTGEN_POLYGON_2XL
- Dynamic warehouse scaling: blocks/txs start small, events/traces start medium
- The legacy code uses macro-heavy patterns (clean_flipside_evm_events, decode_artemis_events, etc.) which are replaced by explicit inline SQL in nextgen
- 20 P2P blacklist addresses exist in legacy - these will carry over when specialty models are migrated
- Supply tracking has complex MATIC-to-POL migration logic (Oct 25, 2023 cutoff) - needs careful handling when migrated
