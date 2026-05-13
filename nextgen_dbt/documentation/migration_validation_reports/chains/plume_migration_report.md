# Chain Migration Report: Plume

## Summary
- **Chain:** Plume (RWAfi L2)
- **Provider:** Goldsky (parquet)
- **Migration Date:** 2026-02-13
- **Migrated By:** @claude_migration
- **PR:** TBD

## Chain Metadata
- **Chain ID:** 98866
- **Native Token:** PLUME (18 decimals)
- **Chain Type:** Layer 2 (Arbitrum Nitro / Orbit chain)
- **Settlement:** Ethereum (chain_id 1)
- **DA Layer:** DAC (formerly Celestia, switched Nov 2025)
- **CoinGecko ID:** plume
- **Block Explorer:** https://explorer.plume.org

## Migration Scope

### Core Models Migrated
| Layer | Models |
|-------|--------|
| RAW | raw_plume_blocks, raw_plume_transactions, raw_plume_events |
| Bronze | bronze_plume_blocks, bronze_plume_transactions, bronze_plume_events |
| Silver | silver_plume_events (active); silver_plume_blocks, silver_plume_transactions (deprecated) |
| Gold | gold_plume_blocks, gold_plume_transactions, gold_plume_events |

### Fact Types
- Blocks (50.7M rows in source)
- Transactions (144M rows in source)
- Events (202.5M rows in source)
- Traces: **NOT AVAILABLE** (no traces parquet table in Goldsky for Plume)

### Tack-In Files
- [x] None needed (chain is "pure")

## Configuration Changes

### chains_seed.csv
- Added entry for `plume` with chain_id `98866`
- Set as `layer-2` with `arbitrum-nitro` tech stack
- DA layer set to `dac`

### dbt_project.yml
- Added `plume` to `evm_chains` variable with `fact_types: ["blocks", "events", "transactions"]`

### protocol_contracts_seed.csv
- Added 25 contracts (7 stablecoins, 14 RWA tokens, 4 yield-bearing tokens)

### protocols_seed.csv
- Added 7 new protocols: `nest_credit`, `superstate`, `midas_rwa`, `fx_protocol`, `yieldfi`, `pay_usd`, `matrixdock`
- Existing protocols reused: `tether`, `stargate`, `plume`, `elixir`, `circle`, `resolv_labs`

## Schema Notes

### Goldsky Blocks Field Names
- Plume blocks parquet uses `number`/`hash` (NOT `block_number`/`block_hash`) - standard Goldsky blocks gotcha
- RAW layer extracts from `parquet_raw:number` and `parquet_raw:hash`

### NULL-Padded Columns (not available in Plume Goldsky source)

**Blocks:**
- `blob_gas_used`, `excess_blob_gas` - EIP-4844 not applicable on Arbitrum Nitro L2
- `parent_beacon_block_root`, `withdrawals`, `withdrawals_root` - No Beacon Chain / not in source
- `receipts_root` - Not in Plume blocks parquet
- `requests_hash` - Prague upgrade not supported
- `uncle_blocks` - Not provided by Goldsky
- `network`, `mix_hash` - Not provided by Goldsky
- `builder_name`, `builder_censors`, `builder_entity`, `builder_category` - Ethereum-specific

**Transactions:**
- `blob_versioned_hashes` - Not in Plume source (available in Ink but not Plume)
- `blob_gas_used`, `blob_gas_price` - EIP-4844 blob fields
- `y_parity`, `access_list`, `authorization_list`, `r`, `s`, `v` - Not provided by Goldsky
- `fallback_price` - No genesis period pricing
- `receipt_l1_blob_base_fee_scalar`, `receipt_l1_base_fee_scalar` - Not in Plume source (unlike Ink)
- `gateway_fee`, `fee_currency`, `gateway_fee_recipient` - Celo-specific, not in Plume

**Extra in source (vs Ink):**
- Blocks: `total_difficulty` (extracted in RAW, not propagated to Bronze since not in unified schema)

### Provider-Specific Transformations
- Gas prices: Already in Wei (no Gwei conversion needed - Goldsky standard)
- Timestamps: Already UTC (no timezone conversion needed)
- Addresses: Normalized to lowercase in Bronze
- Topics: Split from comma-separated string to array in Bronze
- Hex strings: Converted via `goldsky_hex_to_number` macro in Bronze
- L1 fees: Extracted into `l1_fee` (float) and `l1_transaction_metadata` (VARIANT) in Bronze

### Data Flow
- **Blocks:** RAW -> Bronze -> Gold (Silver deprecated)
- **Transactions:** RAW -> Bronze -> Gold (Silver deprecated)
- **Events:** RAW -> Bronze -> Silver -> Gold (Silver active for tx_from/tx_to address enrichment via INNER JOIN to bronze_transactions)

### Warehouse
- Using `NEXTGEN_PLUME_SMALL` / `NEXTGEN_PLUME_XL` (chain-specific warehouses)

## Discovered Contract Addresses (25 total)

### Stablecoins (7)
| Symbol | Address | Decimals | CoinGecko ID |
|--------|---------|----------|--------------|
| USDT | 0xda6087e69c51e7d31b6dbad276a3c44703dfdcad | 6 | tether |
| USDC.e | 0x78add880a697070c1e765ac44d65323a0dcce913 | 6 | stargate-bridged-usdc-plume |
| pUSD | 0xdddd73f5df1f0dc31373357beac77545dc5a6f3f | 6 | plume-usd |
| deUSD | 0x1271656f45e251f588847721ba2c561dd1f0223f | 18 | elixir-deusd |
| PAYUSD | 0xe9e8330a71912f03e54e7d93795acd9a56f070aa | 6 | pay-usd |
| fxUSD | 0xc608dfb90a430df79a8a1edbc8be7f1a0eb4e763 | 18 | f-x-protocol-fxusd |
| USDC | 0x222365ef19f7947e5484218551b56bb3965aa7af | 6 | usd-coin |

### RWA Tokens (18)
| Symbol | Address | Decimals | Protocol |
|--------|---------|----------|----------|
| nETF | 0xdea736937d464d288ec80138bcd1a2e109a200e3 | 6 | Nest Protocol |
| nELIXIR | 0x9fbc367b9bb966a2a537989817a088afcaffdc4c | 6 | Nest Protocol |
| nINSTO | 0xbfc5770631641719cd1cf809d8325b146aed19de | 6 | Nest Protocol |
| nPAYFI | 0xb52b090837a035f93a84487e5a7d3719c32aa8a9 | 6 | Nest Protocol |
| nTBILL | 0xe72fe64840f4ef80e3ec73a1c749491b5c938cb9 | 6 | Nest Protocol |
| nBasis | 0x11113ff3a60c2450f4b22515cb760417259ee94b | 6 | Nest Protocol |
| USTB | 0xe4fa682f94610ccd170680cc3b045d77d9e528a8 | 6 | Superstate |
| USCC | 0x4c21b7577c8fe8b0b0669165ee7c8f67fa1454cf | 6 | Superstate |
| nALPHA | 0x593ccca4c4bf58b7526a4c164ceef4003c6388db | 6 | Nest Protocol |
| nCREDIT | 0xa5f78b2a0ab85429d2dfbf8b60abc70f4cec066c | 6 | Nest Protocol |
| nBTC | 0x02cdb5ccc97d5dc7ed2747831b516669eb635706 | 6 | Nest Protocol |
| fxSAVE | 0x535f7ca9637a5099db568b79a3624cfd6b5fc833 | 18 | f(x) Protocol |
| mEDGE | 0x69020311836d29ba7d38c1d3578736fd3ded03ed | 18 | Midas |
| mBASIS | 0x0c78ca789e826fe339de61934896f5d170b66d78 | 18 | Midas |
| XAUM | 0xa0c4f78a29ead4abf6b7f5b3f0d05c0f3eab8ddf | 18 | Midas |
| wsrUSD | 0x0bbcc2c1991d0af8ec6a5ed922e6f5606923fe15 | 18 | Wrapped Savings rUSD |
| sdeUSD | 0x3f6c8f2efb8cc78c3bab5353e2ad5f19de56d856 | 18 | Elixir |
| yUSD | 0x4772d2e014f9fc3a820c444e3313968e9a5c8121 | 18 | YieldFi |

## Unmigrated Specialty Models

The following models exist in legacy but are NOT part of this migration:

### High Priority (stablecoin/RWA workflows)
- `fact_plume_stablecoin_addresses.sql` - Stablecoin contract definitions
- `fact_plume_stablecoin_balances.sql` - Stablecoin balance tracking
- `fact_plume_stablecoin_supply_by_date_and_chain.sql` - Supply metrics
- `fact_plume_rwa_addresses.sql` - RWA token contract definitions
- `fact_plume_rwa_balances.sql` - RWA balance tracking
- `fact_plume_rwa_supply_by_date_and_chain.sql` - RWA supply metrics

### Medium Priority
- `fact_plume_token_transfers.sql` - Generic ERC-20 transfers
- `fact_plume_address_balances.sql` - Address balance snapshots
- `fact_plume_address_credits.sql` - Address credit tracking
- `fact_plume_address_debits.sql` - Address debit tracking
- `fact_plume_decoded_events.sql` - Decoded event logs

### Analytics
- `fact_plume_fundamental_metrics.sql` - Core chain metrics

### Project-Level (models/projects/plume/)
- `ez_plume_metrics.sql` - Aggregated chain metrics
- `ez_plume_metrics_by_symbol.sql` - Symbol-level metrics

### Protocol-Specific (models/staging/morpho/plume/)
- `fact_morpho_plume_event_*.sql` - 8 Morpho event models
- `fact_morpho_plume_events_agg.sql` - Morpho events aggregate
- `fact_morpho_plume_daily_metrics_by_market.sql` - Morpho daily metrics

## Validation Results (Test Mode - 1 Day)

| Layer | Blocks | Transactions | Events |
|-------|--------|-------------|--------|
| RAW | 226,594 | 277,018 | 284,058 |
| Bronze | 226,594 | 277,018 | 284,058 |
| Silver | - | - | 284,058 |
| Gold | 226,594 | 277,018 | 284,058 |

- **Pipeline tests:** 27/27 PASS
- **UNION ALL compatibility:** Verified against Ink (all 3 fact types)

## Post-Merge Commands

```bash
# After merging, run from ~/dbt/nextgen_dbt:

# Load seeds
dbt seed --select chains_seed protocols_seed protocol_contracts_seed

# Build dimension tables
dbt run --select +gold_chains_metadata +gold_protocol_contracts +gold_protocols_metadata

# Build chain models (test mode first)
dbt run --select chains.evm.plume --vars '{"test_mode": true}'

# If successful, full refresh for production data
dbt run --select chains.evm.plume --full-refresh

# Build unified layer
dbt run --select chains.evm.all
```

## Notes

- **Plume is an Arbitrum Nitro (Orbit) chain**, not OP Stack like Ink. However, Goldsky provides L1 fee fields in the same format, so the transaction model follows the same pattern.
- **DA layer** switched from Celestia to a 1-of-1 DAC in Nov 2025 (noted by L2BEAT as centralization concern). Set to `dac` in chains_seed.
- **No traces available** - Goldsky does not provide traces parquet for Plume. This is the same situation as Abstract and Berachain.
- **25 contract addresses** surfaced from legacy code and added to protocol_contracts_seed.csv with 7 new protocols in protocols_seed.csv.
- **XAUM** attributed to Matrixdock (Matrixport Group) rather than Midas based on research.
- **Pre-existing CSV bugs fixed:** sbc row in protocols_seed (extra comma), circle CCTP row in protocol_contracts_seed (missing field).
- **Reference implementation:** Follows Ink Goldsky pattern (`nextgen_dbt/models/chains/evm/ink/goldsky/`)
