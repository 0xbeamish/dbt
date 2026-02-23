# Chain Migration Report: Codex

## Summary
- **Chain:** codex
- **Provider:** Goldsky
- **Migration Date:** 2026-02-13
- **Migrated By:** @claude_migration
- **PR:** TBD
- **Status:** New chain onboarding (no legacy tables)

## Chain Metadata
| Field | Value | Source |
|-------|-------|--------|
| Chain ID | 81224 | [Chainlist](https://chainlist.org) |
| VM Type | EVM | OP Stack L2 |
| Native Token | ETH (18 decimals) | [Codex Docs](https://docs.codex.xyz/) |
| Gas Token | ETH (18 decimals) | Same as native |
| Chain Type | layer-2 | [L2BEAT](https://l2beat.com/scaling/projects/codex) |
| Tech Stack | op-stack | Conduit-hosted |
| DA Layer | ethereum | [Codex Docs](https://docs.codex.xyz/developer/mainnet.html) |
| Settlement | Ethereum (chain_id=1) | Standard OP Stack |
| CoinGecko ID | ethereum | Native token is ETH |
| Block Explorer | https://explorer.codex.xyz | Blockscout |

## Migration Scope

### Core Models Migrated
| Layer | Models | Status |
|-------|--------|--------|
| RAW | raw_codex_blocks, raw_codex_transactions, raw_codex_events, raw_codex_traces | Created |
| Bronze | bronze_codex_blocks, bronze_codex_transactions, bronze_codex_events, bronze_codex_traces | Created |
| Silver | silver_codex_blocks (disabled), silver_codex_transactions (disabled), silver_codex_events (active), silver_codex_traces (active) | Created |
| Gold | gold_codex_blocks, gold_codex_transactions, gold_codex_events, gold_codex_traces | Created |

### Architecture Decisions
- **Silver blocks/transactions:** Deprecated (disabled) — Gold reads directly from Bronze, consistent with Ink/Unichain pattern
- **Silver events/traces:** Active — required for tx_from_address/tx_to_address enrichment via JOIN to bronze_transactions (Goldsky doesn't provide these in logs/traces)
- **Warehouse:** Uses `NEXT_GEN_SMALL` / `NEXT_GEN_XL` (no chain-specific warehouse)
- **Reference implementation:** Ink (OP Stack L2 on Goldsky) — identical architecture

### Tack-In Files
- Chain is PURE (no tack-ins needed) — new chain with no genesis transactions or backfills

### Override Columns (Events Only)
- `has_override`: FALSE placeholder (no override source)
- `override_event_type`: NULL placeholder
- `override_decoded_log`: NULL placeholder

## Configuration Changes

### chains_seed.csv
- Added entry for `codex` with chain_id `81224`
- Fields: evm, eip155, layer-2, op-stack, ethereum DA, settlement_chain_id=1

### dbt_project.yml
- Added `codex` to `evm_chains` variable with all 4 fact_types: [blocks, events, traces, transactions]

### protocol_contracts_seed.csv
- No contracts added (new chain, no legacy hardcoded addresses identified)
- Stablecoin contracts (USDC) can be added when available on Codex

## Schema Notes

### Column Source
- Columns modeled from the average of 3 Goldsky OP Stack L2 reference chains: **Ink**, **Unichain**, **Plasma**
- All 4 fact types use identical column structures to Ink (closest match)

### NULL-Padded Columns in Bronze (not available from Goldsky)
- `blob_gas_used`, `excess_blob_gas` — EIP-4844 blob gas not in Goldsky blocks
- `uncle_blocks` — Not provided by Goldsky
- `parent_beacon_block_root` — Ethereum Beacon Chain specific
- `withdrawals` — Ethereum Beacon Chain specific
- `requests_hash` — Prague upgrade specific
- `network`, `mix_hash` — Not provided by Goldsky
- `builder_name`, `builder_censors`, `builder_entity`, `builder_category` — Ethereum MEV-specific
- `y_parity`, `access_list`, `authorization_list`, `r`, `s`, `v` — Signature fields not provided by Goldsky
- `blob_gas_used` (tx), `blob_gas_price`, `fallback_price` — Not applicable for OP Stack L2

### L2-Specific Fields
- `l1_fee` — Extracted from Goldsky receipt_l1_fee (OP Stack L1 DA fee)
- `l1_transaction_metadata` — VARIANT object containing: l1_gas_used, l1_gas_price, l1_fee_scalar, l1_blob_base_fee, l1_blob_base_fee_scalar, l1_block_number, l1_base_fee_scalar, gateway_fee, fee_currency, gateway_fee_recipient

### Provider-Specific Transformations
- Gas price: Already in Wei from Goldsky (no Gwei conversion needed)
- Hex fields: Converted via `goldsky_hex_to_number` macro
- Topics: Split from comma-separated string to array in Bronze
- Addresses: Normalized to lowercase in Bronze
- Timestamps: Already UTC from Goldsky (`timestamp_ntz` direct cast)

## Validation Results

| Check | Status | Notes |
|-------|--------|-------|
| All layers compile | Pending | Blocks data not yet available in Goldsky |
| Schema matches reference (Ink) | ✅ | Identical column structure |
| Chain seed added | ✅ | chains_seed.csv updated |
| dbt_project.yml updated | ✅ | evm_chains entry added |
| Schema.yml for all layers | ✅ | 4 schema files with tests |
| Override columns on events | ✅ | FALSE/NULL placeholders |
| No transforms in RAW | ✅ | Type casting only |
| NULL-padding in Bronze only | ✅ | All NULL-padded columns in Bronze |

## Important Note: Blocks Data Availability

**Blocks data is NOT currently available in Goldsky for Codex.** The models have been written as if the parquet sources exist (`raw_codex_blocks_parquet`, `raw_codex_transactions_parquet`, `raw_codex_logs_parquet`, `raw_codex_traces_parquet`). Once Goldsky begins ingesting Codex data, these models should work without modification.

## Unmigrated Specialty Models

N/A — This is a new chain onboarding, not a legacy migration. No specialty models exist.

## Post-Merge Commands

```bash
# After merging, run from ~/dbt/nextgen_dbt:

# Load seeds
dbt seed --select chains_seed

# Build dimension tables
dbt run --select +gold_chains_metadata

# Build chain models (full refresh for initial load)
# NOTE: Wait until Goldsky parquet sources are available
dbt run --select chains.evm.codex --full-refresh

# Build unified layer
dbt run --select chains.evm.all
```

## File Inventory (21 files)

```
nextgen_dbt/models/chains/evm/codex/goldsky/
├── raw/
│   ├── codex_sources.yml
│   ├── raw_codex_blocks.sql
│   ├── raw_codex_events.sql
│   ├── raw_codex_transactions.sql
│   ├── raw_codex_traces.sql
│   └── schema.yml
├── bronze/
│   ├── bronze_codex_blocks.sql
│   ├── bronze_codex_events.sql
│   ├── bronze_codex_transactions.sql
│   ├── bronze_codex_traces.sql
│   └── schema.yml
├── silver/
│   ├── silver_codex_blocks.sql (disabled)
│   ├── silver_codex_events.sql
│   ├── silver_codex_transactions.sql (disabled)
│   ├── silver_codex_traces.sql
│   └── schema.yml
└── gold/
    ├── gold_codex_blocks.sql
    ├── gold_codex_events.sql
    ├── gold_codex_transactions.sql
    ├── gold_codex_traces.sql
    └── schema.yml
```
