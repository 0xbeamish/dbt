# Chain Migration Report: Unichain

## Summary
- **Chain:** unichain
- **Provider:** Goldsky
- **Migration Date:** 2026-02-10
- **Migrated By:** @chrisrogers
- **PR:** TBD

## Migration Scope

### Core Models Migrated
| Layer | Models |
|-------|--------|
| RAW | raw_unichain_transactions, raw_unichain_events |
| Bronze | bronze_unichain_transactions, bronze_unichain_events |
| Silver | silver_unichain_events (active), silver_unichain_transactions (disabled) |
| Gold | gold_unichain_transactions, gold_unichain_events |

### Source Tables
- `LANDING_DATABASE.PROD_LANDING.raw_unichain_transactions_parquet`
- `LANDING_DATABASE.PROD_LANDING.raw_unichain_logs_parquet`

**Note:** Blocks and traces parquet tables do NOT exist for Unichain. Only transactions and events are available (same pattern as Soneium).

### Tack-In Files
- [x] None needed (chain is "pure" - no genesis transactions or backfills)

## Chain Metadata

| Field | Value | Source |
|-------|-------|--------|
| chain | unichain | - |
| chain_id | 130 | [Unichain Docs](https://docs.unichain.org/docs/technical-information/network-information) |
| vm_type | evm | - |
| chain_type | layer-2 | [L2BEAT](https://l2beat.com/scaling/projects/unichain) |
| tech_stack | op-stack | [Unichain Docs](https://docs.unichain.org/) |
| da_layer | ethereum | [L2BEAT](https://l2beat.com/scaling/projects/unichain) |
| settlement_chain_id | 1 (Ethereum) | - |
| native_token | ETH (18 decimals) | - |
| gas_token | ETH (18 decimals) | - |
| coingecko_id | ethereum | [CoinGecko](https://www.coingecko.com/en/coins/ethereum) |
| block_explorer | https://uniscan.xyz | [Unichain Docs](https://docs.unichain.org/docs/tools/block-explorers) |
| launch_date | 2024-11-04 | Legacy code |

## Configuration Changes

### chains_seed.csv
- Added entry for `unichain` with chain_id `130`, L2 OP Stack, ETH native token

### dbt_project.yml
- Added `unichain` to `evm_chains` variable with `fact_types: ["events", "transactions"]`
- Added Goldsky provider configuration for RAW/BRONZE/SILVER/GOLD schemas

### protocol_contracts_seed.csv
- Added 3 contracts:
  - 1 bridge: `0x81014f44b0a345033bb2b3b21c7a1a308b35feea` (L1 Bridge Portal on Ethereum)
  - 2 infrastructure: L1 Batch Submitters on Ethereum (`0xff00...0130`, `0x2f12d621...`)

### protocols_seed.csv
- Added `unichain` protocol (infrastructure, blockchain, l2)

## Architecture Notes

### Data Flow
```
Transactions: RAW -> Bronze -> [Silver DISABLED] -> Gold (Bronze direct)
Events:       RAW -> Bronze -> Silver (tx join)   -> Gold (from Silver)
```

### Reference Implementation
- Primary: Soneium (`nextgen_dbt/models/chains/evm/soneium/goldsky/`) - identical architecture (OP Stack L2 Goldsky, events + transactions only)
- Secondary: Worldchain (`nextgen_dbt/models/chains/evm/worldchain/goldsky/`) - OP Stack L2 Goldsky with all 4 fact types

### L2-Specific Handling (OP Stack)
- **L1 fee extraction:** `receipt_l1_fee` converted to `l1_fee` (float)
- **L1 metadata:** All L1 fields packaged into `l1_transaction_metadata` (VARIANT JSON)
- **L1 fields include:** l1_gas_used, l1_gas_price, l1_fee_scalar, l1_blob_base_fee, l1_blob_base_fee_scalar, l1_block_number, l1_base_fee_scalar, gateway_fee, fee_currency, gateway_fee_recipient

### Goldsky-Specific Patterns
- **Topics:** Parsed from comma-separated string to array + individual topic_0-3
- **Hex conversion:** Uses `goldsky_hex_to_number` macro for string-to-number conversion
- **Silver enrichment:** Events join to transactions for `tx_from_address` / `tx_to_address`
- **Gas values:** Already in Wei (no Gwei conversion needed, unlike Flipside)

### Warehouse Configuration
- Uses `NEXTGEN_UNICHAIN_MEDIUM` / `NEXTGEN_UNICHAIN_2XL` (chain-specific, upsized from SMALL/XL)
- **NOTE:** These warehouses need to be created before running models

## Validation Results

| Check | Status |
|-------|--------|
| All models compile | PASS |
| dbt_project.yml updated | PASS |
| chains_seed.csv updated | PASS |
| Protocol codes verified | PASS |

## Unmigrated Specialty Models

The following models exist in legacy but are NOT part of this core migration:

### High Priority (bridge workflow)
- `fact_unichain_bridge_transfers.sql` - L1 bridge transfers (uses Superchain bridge macros)
- `fact_unichain_bridge_complete_transfers.sql` - Combined L1+L2 bridge transfers
- `fact_unichain_bridge_flows.sql` - Bridge flow aggregations
- `fact_unichain_l1_bridge_transfers.sql` - L1 native bridge transfers
- `fact_unichain_l2_bridge_transfers.sql` - L2 native bridge transfers

### Medium Priority
- `fact_unichain_token_transfers.sql` - ERC-20 token transfers
- `fact_unichain_decoded_events.sql` - Decoded event logs

### Analytics / Metrics
- `fact_unichain_daily_dex_volumes.sql` - DEX volume aggregations (uses Dune data)
- `fact_unichain_fundamental_metrics.sql` - DAA, txns, fees, L1 cost metrics

### Projects
- `ez_unichain_metrics.sql` - Metrics rollup for Unichain

## Post-Merge Commands

```bash
# After merging, run from ~/dbt/nextgen_dbt:

# 1. Create warehouses (if they don't exist - run manually in Snowflake):
# CREATE WAREHOUSE NEXTGEN_UNICHAIN_2XL WITH WAREHOUSE_SIZE = 'X2LARGE' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE;
# CREATE WAREHOUSE NEXTGEN_UNICHAIN_MEDIUM WITH WAREHOUSE_SIZE = 'MEDIUM' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE;

# 2. Load seeds
dbt seed --select chains_seed protocol_contracts_seed protocols_seed

# 3. Build dimension tables
dbt run --select +gold_chains_metadata +gold_protocol_contracts +gold_protocols_metadata

# 4. Build chain models (test mode first)
dbt build -s models/chains/evm/unichain/ --vars '{"test_mode": true}'

# 5. Full refresh for production data
dbt run -s models/chains/evm/unichain/ --full-refresh

# 6. Build unified layer
dbt run -s chains.evm.all
```

## Notes

- Unichain launched on November 4, 2024 as part of the Optimism Superchain
- Built by Uniswap Labs with Flashbots TEE sequencer technology
- Block times are ~1-2 seconds with 200-250ms "Flashblocks" sub-blocks
- The legacy `fact_unichain_transactions` model is materialized as `table` (not incremental) despite containing `is_incremental()` logic (dead code)
- The legacy `fact_unichain_decoded_events` uses the `ETHEREUM` warehouse (likely copy-paste artifact)
