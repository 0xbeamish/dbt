# Chain Migration Report: Story

## Summary
- **Chain:** story
- **Provider:** Goldsky
- **Migration Date:** 2026-02-10
- **Migrated By:** @chrisrogers
- **Chain ID:** 1514 (EIP-155)
- **Native Token:** IP (18 decimals)
- **CoinGecko ID:** story
- **Chain Type:** Layer-1

## Migration Scope

### Core Models Migrated
| Layer | Models |
|-------|--------|
| RAW | raw_story_blocks, raw_story_transactions, raw_story_events |
| Bronze | bronze_story_blocks, bronze_story_transactions, bronze_story_events |
| Silver | silver_story_events (active), silver_story_blocks (disabled), silver_story_transactions (disabled) |
| Gold | gold_story_blocks, gold_story_transactions, gold_story_events |

### Tack-In Files
- [x] None needed (chain is "pure")

### Silver Layer Notes
- **Blocks & Transactions**: Silver disabled (pass-through) - Gold reads directly from Bronze
- **Events**: Silver active - required because Goldsky does NOT provide tx_from/tx_to in logs; Silver joins to transactions for enrichment

## Configuration Changes

### chains_seed.csv
- Added entry for `story` with chain_id `1514`, native token IP, CoinGecko ID `story`

### dbt_project.yml
- Added `story` to `evm_chains` variable with fact_types: [blocks, events, transactions]
- Added Story Goldsky chain config under `chains.evm.story.goldsky`

### protocol_contracts_seed.csv
- Added 1 contract:
  - 1 treasury/burn address: `0xcccccc0000000000000000000000000000000001` (staking burn precompile)

### protocols_seed.csv
- Added 1 new protocol: `story` (infrastructure, smart-contracts)

## Schema Notes

### Source Columns (from Legacy Code Analysis)
Story Goldsky parquet matches the standard Goldsky superset schema with these chain-specific notes:

**Blocks:**
- Has `total_difficulty` (included in RAW but not mapped to Bronze output - not part of standard schema)
- Has `receipts_root` (available in parquet, mapped through)
- Does NOT have `sha3_uncles` (NULL-padded in Bronze)
- Does NOT have `withdrawals_root` (NULL-padded in Bronze)

**Transactions:**
- Has standard Goldsky superset including L1 fee fields, Celo fields, EIP-4844 fields
- L1 fee fields present in parquet but empty (Story is L1)
- Celo-specific fields present in parquet but empty

### NULL-Padded Columns (Bronze layer)

**Blocks:**
- `blob_gas_used`, `excess_blob_gas` - Not provided by Goldsky
- `sha3_uncles` - Not available in Story parquet
- `uncle_blocks` - Not provided by Goldsky
- `parent_beacon_block_root` - Ethereum-specific
- `withdrawals`, `withdrawals_root` - Not available in Story parquet
- `requests_hash` - Ethereum Prague upgrade specific
- `network`, `mix_hash` - Not provided by Goldsky
- `builder_name`, `builder_censors`, `builder_entity`, `builder_category` - Ethereum-specific

**Transactions:**
- `blob_gas_used`, `blob_gas_price` - Not provided by Goldsky
- `y_parity`, `access_list`, `authorization_list`, `r`, `s`, `v` - Signature fields not in Goldsky
- `fallback_price` - No genesis transactions
- `l1_fee`, `l1_transaction_metadata` - NULL (Story is L1)

**Events:**
- `origin_function_signature`, `tx_succeeded` - Not in Goldsky logs (tx_from/tx_to enriched in Silver)
- Override columns: `has_override = FALSE`, `override_event_type = NULL`, `override_decoded_log = NULL`

### Provider-Specific Transformations
- Gas prices: Already in Wei (no Gwei conversion needed - unlike Flipside)
- Timestamps: Already UTC (no timezone conversion needed - unlike Dune)
- Topics: Comma-separated string split in Bronze with `SPLIT()` and `split_part()`
- Hex values: Converted via `goldsky_hex_to_number` macro
- Addresses: Normalized to lowercase in Bronze

## Reference Implementation
- Primary reference: **Plasma** (Goldsky L1 with all 4 fact types)

## Warehouse Configuration
- Uses `NEXTGEN_STORY_SMALL` / `NEXTGEN_STORY_XL` warehouses (chain-specific)
- Legacy uses `STORY` warehouse

## Validation Results

| Check | Status |
|-------|--------|
| All models compile | Compile successful (schema errors expected for new chain) |
| Model count correct | 10 models (3 RAW + 3 Bronze + 1 Silver active + 3 Gold) |
| Protocol codes verified | story protocol added to protocols_seed.csv |
| CoinGecko ID verified | `story` (corrected from `story-2` during validation) |

## Unmigrated Specialty Models

The following models exist in legacy but are NOT part of this core migration:

### High Priority
- `fact_story_fundamental_metrics.sql` - DAU, txns, fees aggregation (uses `get_goldsky_chain_fundamental_metrics`)
- `fact_story_issued_supply_and_float.sql` - Supply tracking with gas burns and staking burns

### Medium Priority
- `ez_story_metrics.sql` (in `models/projects/story/core/`) - EZ metrics dashboard combining fundamentals, supply, and pricing

### Dependencies for Specialty Models
- `story_daily_supply_data` - Referenced by issued_supply model (seed or external data)
- `fact_coingecko_token_date_adjusted` - CoinGecko pricing (existing reference)
- `dim_date_spine` - Date dimension (existing reference)

## Post-Merge Commands

```bash
# After merging, run from ~/dbt/nextgen_dbt:

# Load seeds
dbt seed --select chains_seed protocol_contracts_seed protocols_seed

# Build dimension tables
dbt run --select +gold_chains_metadata +gold_protocol_contracts +gold_protocols_metadata

# Build chain models (full refresh for initial load)
dbt run --select chains.evm.story --full-refresh

# Build unified layer
dbt run --select chains.evm.all
```

## Notes

- Story mainnet launched February 13, 2025 - relatively new chain
- Story uses CometBFT (Tendermint-based PoS) consensus with a custom Geth EVM execution layer
- No traces source (`raw_story_traces_parquet`) exists in PROD_LANDING - traces excluded from migration
- The staking burn contract `0xcccccc...0001` is a precompile that receives IP tokens burned via staking penalties
