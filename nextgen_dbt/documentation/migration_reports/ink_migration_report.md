# Chain Migration Report: Ink

## Summary
- **Chain:** Ink (Kraken L2)
- **Provider:** Goldsky
- **Migration Date:** 2026-02-11
- **Migrated By:** @chrisrogers
- **Chain ID:** 57073
- **Tech Stack:** OP Stack (Optimism Superchain)
- **Native/Gas Token:** ETH
- **Reference Implementation:** Unichain (most recent OP Stack Goldsky chain)

## Migration Scope

### Core Models Migrated
| Layer | Models | Status |
|-------|--------|--------|
| RAW | raw_ink_blocks, raw_ink_transactions, raw_ink_events, raw_ink_traces | Active |
| Bronze | bronze_ink_blocks, bronze_ink_transactions, bronze_ink_events, bronze_ink_traces | Active |
| Silver | silver_ink_events (tx enrichment), silver_ink_traces (tx enrichment) | Active |
| Silver | silver_ink_transactions, silver_ink_blocks | Deprecated (disabled) |
| Gold | gold_ink_blocks, gold_ink_transactions, gold_ink_events, gold_ink_traces | Active |

### Data Availability
- **Blocks:** Available via `raw_ink_blocks_parquet` (onboarded 2026-02-11)
- **Transactions:** Available via `raw_ink_transactions_parquet`
- **Events:** Available via `raw_ink_logs_parquet`
- **Traces:** Available via `raw_ink_traces_parquet` (onboarded 2026-02-11)

### Tack-In Files
- [x] None needed (chain is "pure" - launched December 2024)

## Configuration Changes

### chains_seed.csv
- Added entry for `ink` with chain_id `57073`
- L2 fields: settlement_chain_id=1, tech_stack=op-stack, da_layer=ethereum

### dbt_project.yml
- Added `ink` model path config (raw/bronze/silver/gold with INK schema)
- Added `ink` to `evm_chains` variable with fact_types: ["blocks", "events", "transactions", "traces"]

### protocol_contracts_seed.csv
- No contracts added for core migration (all discovered contracts are specialty model dependencies)

## Schema Notes

### Source Structure (Goldsky Parquet)
- All values come as VARCHAR strings from Goldsky parquet
- Topics provided as comma-separated string (split in Bronze)
- Goldsky does NOT provide tx_from/tx_to in logs (joined in Silver)
- Gas prices already in Wei (no Gwei conversion needed)

### Goldsky-Specific Transformations (Bronze)
- Hex/decimal string conversion via `goldsky_hex_to_number()` macro
- Address normalization: `LOWER()` all addresses
- Topics parsing: comma-separated string → array + individual topic columns
- L1 fee extraction: `l1_fee` + `l1_transaction_metadata` VARIANT object
- Row hashing: MD5 of mutable fields for incremental change detection

### NULL-Padded Columns (not available from Goldsky)
- `y_parity`, `access_list`, `authorization_list`, `r`, `s`, `v` - Signature fields
- `blob_gas_used`, `blob_gas_price` - Not provided by Goldsky
- `fallback_price` - Not applicable

## Discovered Contract Addresses (Specialty Models)

The following addresses were found in legacy code but are NOT part of the core migration:

| Address | Type | Protocol | Legacy Model |
|---------|------|----------|-------------|
| `0x88ff1e5b602916615391f55854588efcbb7663f0` | Bridge (Superchain L1) | Optimism | `fact_ink_l1_bridge_transfers.sql` |
| `0x2816cf15f6d2a220e789aa011d5ee4eb6c47feba` | DeFi (Lending Pool) | Tydro | `fact_tydro_ink_*.sql` |
| `0x4f221e5c0b7103f7e3291e10097de6d9e3bfc02d` | DeFi (Data Provider) | Tydro | `fact_tydro_ink_deposits_borrows_int.sql` |
| `0x1cb6de532588fca4a21b7209de7c456af8434a65` | Token (USDT0) | Tether | `fact_usdt0_ink_*.sql` |
| `0x0200c29006150606b650577bbe7b6248f58470c1` | Bridge (OFT Proxy) | Tether/LayerZero | `fact_usdt0_ink_*.sql` |

**Note:** `tydro` protocol does not exist in `protocols_seed.csv` yet. Must be added before migrating Tydro specialty models.

## Validation Results

| Check | Status |
|-------|--------|
| dbt compile passes | Completed |
| All 14 models discovered (4 RAW + 4 Bronze + 2 Silver active + 4 Gold) | Completed |
| Schema matches Plasma/Abstract Goldsky reference | Completed |
| UNION ALL compatible (fact_types) | blocks, events, transactions, traces |
| Pipeline tests configured | Completed |
| Legacy comparison tests configured | Completed (tx + events) |
| Blocks parquet table landing | Pending (onboarded 2026-02-11) |
| Traces parquet table landing | Pending (onboarded 2026-02-11) |

## Unmigrated Specialty Models

The following models exist in legacy but are NOT part of this core migration:

### Bridge Models (requires bridge workflow)
- `fact_ink_bridge_transfers.sql` - Superchain decoded bridge events
- `fact_ink_l1_bridge_transfers.sql` - L1 native bridge transfers
- `fact_ink_l2_bridge_transfers.sql` - L2 native bridge transfers
- `fact_ink_bridge_complete_transfers.sql` - Complete bridge reconciliation
- `fact_ink_bridge_flows.sql` - Daily bridge volume aggregation

### Token/DeFi Models (requires stablecoin/token workflow)
- `fact_ink_token_transfers.sql` - ERC-20 token transfers
- `fact_ink_decoded_events.sql` - Decoded events

### Metrics Models
- `fact_ink_fundamental_metrics.sql` - Chain fundamental metrics
- `fact_ink_daily_dex_volumes.sql` - DEX volume aggregation

### Project Models
- `ez_ink_metrics.sql` - Main metrics rollup (in `models/projects/ink/core/`)

### Protocol-Specific (other staging folders)
- Tydro lending models (deposits, borrows, liquidation revenue)
- USDT0 LayerZero OFT models (sent/received events)

## Post-Merge Commands

```bash
# After merging, run from ~/dbt/nextgen_dbt:

# Load seeds
dbt seed --select chains_seed

# Build dimension tables
dbt run --select +gold_chains_metadata

# Build chain models (test mode first)
dbt run --select chains.evm.ink --vars '{"test_mode": true}'

# If successful, full refresh for production data
dbt run --select chains.evm.ink --full-refresh

# Build unified layer
dbt run --select chains.evm.all
```

## Notes

- Ink launched December 2024, so it's a recent chain with clean data
- OP Stack L2 pattern matches Unichain, Soneium, Worldchain implementations
- Uses `NEXTGEN_INK_SMALL` / `NEXTGEN_INK_XL` warehouses (chain-specific)
- Goldsky superset fields (Celo gateway_fee, etc.) are preserved in RAW but typically NULL for OP Stack
