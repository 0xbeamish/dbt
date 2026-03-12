# X402 Protocol & Agentic Payments - Technical Documentation

This document provides technical documentation for the x402 analytics pipeline in the Artemis dbt repository.

## Table of Contents
1. [Overview](#overview)
2. [Data Architecture](#data-architecture)
3. [EVM Chain Macro](#evm-chain-macro)
4. [Multi-Chain Support](#multi-chain-support)
5. [Fraud Detection System](#fraud-detection-system)
6. [Facilitators](#facilitators)
7. [Adding New Chains](#adding-new-chains)
8. [Operational Procedures](#operational-procedures)

---

## Overview

**X402** is a micropayments/agentic payments protocol enabling AI agents to pay for services programmatically. The name references HTTP status code 402 ("Payment Required").

### Protocol Mechanics

1. **AuthorizationUsed Events**: Core protocol events emitted when payments are processed
   - Event signature: `0x98de503528ee59b575ef0c0a2576a82497bfc029a5685b209e9ec333479b10a5`
2. **Facilitators**: Service providers that process X402 transactions (e.g., Coinbase CDP, PayAI)
3. **Buyers**: Addresses paying for services
4. **Sellers**: Service providers receiving payments

### Key Metrics

| Metric | Description |
|--------|-------------|
| `txns` | Total transaction count |
| `volume` | Total USD volume |
| `real_txns` | Legitimate (non-fraud) transaction count |
| `gamed_txns` | Fraudulent transaction count |
| `real_volume` | Legitimate USD volume |
| `gamed_volume` | Fraudulent USD volume |
| `avg_txn_size` | Average transaction size (volume/txns) |
| `percent_gamed_txns` | Fraud rate by transaction count |
| `percent_gamed_volume` | Fraud rate by volume |
| `sellers` | Count of sellers with 2+ unique buyers |

---

## Data Architecture

### Schema Overview

```
┌────────────────────────────────────────────────────────────────┐
│                     DLT_LANDING (Raw Data)                     │
├────────────────────────────────────────────────────────────────┤
│ raw_x402_facilitators     │ Facilitator addresses from x402scan│
│ raw_x402_watch_facilitators│ Community-sourced facilitators    │
│ raw_x402_bazaar           │ Coinbase Bazaar marketplace data   │
│ raw_server_labels         │ Server wallet descriptions/URLs    │
└────────────────────────────────────────────────────────────────┘
                              ↓
┌────────────────────────────────────────────────────────────────┐
│                    Staging Layer (DBT)                         │
├────────────────────────────────────────────────────────────────┤
│ dim_x402_facilitators     │ Unified facilitator dimension      │
│ dim_x402_servers          │ Server metadata dimension          │
│ fact_x402_<chain>_txns    │ Per-chain transaction facts (7)    │
│ int_x402_funded_pairs_*   │ Wash trading pair detection        │
│ int_x402_relevant_transfers_* │ Token transfer analysis        │
│ fact_x402_all_txns        │ Union of all chains + fraud flags  │
│ fact_x402_agg_txns        │ Aggregated metrics                 │
└────────────────────────────────────────────────────────────────┘
                              ↓
┌────────────────────────────────────────────────────────────────┐
│                    Core Metrics (X402 DB)                      │
├────────────────────────────────────────────────────────────────┤
│ ez_x402_metrics           │ Daily platform-wide metrics        │
│ ez_x402_metrics_by_chain  │ Metrics per blockchain             │
│ ez_x402_metrics_by_token  │ Metrics per token                  │
│ ez_x402_metrics_by_category│ Metrics per server category       │
│ ez_x402_metrics_by_protocol│ Metrics per facilitator           │
│ ez_x402_metrics_by_bucket │ Category + Chain combination       │
│ ez_x402_metrics_by_version│ Protocol version metrics           │
└────────────────────────────────────────────────────────────────┘
```

### Model Types

| Prefix | Purpose | Example |
|--------|---------|---------|
| `fact_x402_*` | Per-chain transaction extraction | `fact_x402_base_txns` |
| `int_x402_*` | Intermediate models (prices, wash trading) | `int_x402_funded_pairs_base` |
| `dim_x402_*` | Dimension tables (facilitators, servers) | `dim_x402_facilitators` |
| `ez_x402_*` | Final analytics tables | `ez_x402_metrics` |

---

## EVM Chain Macro

### Overview

All EVM chain `fact_x402_<chain>_txns` models use the `fact_x402_evm_txns` macro to generate consistent SQL. This reduces code duplication and ensures all EVM chains follow the same logic.

**Location**: `macros/x402/fact_x402_evm_txns.sql`

**Important**: This macro is for **EVM chains ONLY**. Solana uses a completely different approach (facilitator signers instead of AuthorizationUsed events) and does NOT use this macro.

### How It Works

On EVM chains, x402 transactions are identified by the AuthorizationUsed event:
- Event Signature: `0x98de503528ee59b575ef0c0a2576a82497bfc029a5685b209e9ec333479b10a5`

The transaction's `from_address` is the "facilitator" - the entity that processed the payment. Known facilitators are stored in `dim_x402_facilitators`. Unknown facilitators are labeled as 'other'.

### Output Schema

| Column              | Type      | Description                              |
|---------------------|-----------|------------------------------------------|
| date                | DATE      | Transaction date (UTC)                   |
| tx_hash             | STRING    | Transaction hash                         |
| event_index         | INTEGER   | Event index within transaction           |
| chain               | STRING    | Chain name (e.g., 'base', 'arbitrum')    |
| facilitator_address | STRING    | Address of the x402 facilitator          |
| facilitator_name    | STRING    | Name of facilitator or 'other'           |
| buyer_address       | STRING    | Address paying for the service           |
| seller_address      | STRING    | Address receiving payment                |
| token_address       | STRING    | Token contract address                   |
| token_symbol        | STRING    | Token symbol (e.g., 'USDC')              |
| amount_usd          | FLOAT     | Payment amount in USD                    |

### Macro Parameters

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `chain` | string | Yes | Chain identifier (e.g., 'base', 'arbitrum') |
| `facilitator_chains` | list | Yes | Chains to filter facilitators from. Usually `[chain]`, but Polygon uses `['polygon', 'base']` |
| `launch_date` | string | Yes | Date when x402 launched on this chain (e.g., '2025-05-01') |
| `events_config` | dict | Yes | Configuration for the events source table |
| `transactions_config` | dict | Yes | Configuration for the transactions source table |
| `token_transfers_config` | dict | Yes | Configuration for the token transfers source table |
| `token_prices_model` | string | Yes | Name of the `int_x402_token_prices_<chain>` model (ref only, not source) |
| `token_metadata_config` | dict | Yes | Configuration for token metadata source |

### Configuration Dict Details

**events_config**:
- `type`: 'ref' or 'source'
- `name`: Model name (for ref) or `[source_name, table_name]` (for source)
- `tx_hash_col`: Column for transaction hash (default: 'tx_hash')
- `topic_filter_col`: Column for topic filtering (default: `topics[0]::STRING`)
- `topic_filter_op`: Comparison operator (default: '=')

**transactions_config**:
- `type`: 'ref' or 'source'
- `name`: Model name or `[source_name, table_name]`
- `tx_hash_col`: Column for transaction hash (default: 'tx_hash')
- `from_address_col`: Column for sender address (default: 'from_address')
- `block_timestamp_col`: Column for timestamp (default: 'block_timestamp')

**token_transfers_config**:
- `type`: 'ref' or 'source'
- `name`: Model name or `[source_name, table_name]`
- `tx_hash_col`: Column for transaction hash (default: 'tx_hash')
- `amount_col`: Column for transfer amount (default: 'amount')
- `from_address_col`: Column for origin address (default: 'origin_from_address')
- `event_index_col`: Column for event index, or none to use event's index
- `block_timestamp_col`: Column for timestamp (default: 'block_timestamp')

**token_metadata_config**:
- `type`: 'ref' or 'source'
- `name`: Model name or `[source_name, table_name]`
- `address_col`: Column for token address (default: 'address')
- `symbol_col`: Column for token symbol (default: 'symbol')

### Example Usage

```sql
{{ fact_x402_evm_txns(
    chain='base',
    facilitator_chains=['base'],
    launch_date='2025-05-01',
    events_config={
        'type': 'ref',
        'name': 'fact_base_events',
        'tx_hash_col': 'transaction_hash',
        'topic_filter_col': 'topic_zero'
    },
    transactions_config={
        'type': 'ref',
        'name': 'fact_base_transactions_v2'
    },
    token_transfers_config={
        'type': 'ref',
        'name': 'fact_base_token_transfers',
        'tx_hash_col': 'transaction_hash',
        'amount_col': 'amount_native',
        'from_address_col': 'from_address'
    },
    token_prices_model='int_x402_token_prices_base',
    token_metadata_config={
        'type': 'source',
        'name': ['BASE_FLIPSIDE', 'dim_contracts']
    }
) }}
```

### Incremental Behavior

- **Default**: 3-day lookback from MAX(date) in the table
- **Override**: Pass `--vars '{"backfill_date": "2025-01-01"}'` for custom start

---

## Multi-Chain Support

### Supported Chains (7 Total)

| Chain | Data Source | Launch Date | Notes |
|-------|-------------|-------------|-------|
| Base | Flipside (ref) | 2025-05-01 | Highest volume, uses ref() for events/transactions |
| Solana | Flipside | 2025-05-01 | **Does NOT use macro** - uses facilitator signers |
| Polygon | Flipside (source) | 2025-05-01 | Facilitator filter includes 'base' too |
| Arbitrum | Flipside (source) | 2025-10-21 | Uses source() for all Flipside tables |
| Avalanche | Flipside (source) | 2025-10-31 | Uses source() for all Flipside tables |
| BSC | Flipside (source) | 2025-10-25 | Uses source() for all Flipside tables |
| Sei | Dune | 2025-11-08 | Uses Dune source |

### Chain-Specific Considerations

- **Solana**: Addresses are case-sensitive (base58) - NEVER use LOWER(). Uses completely different detection logic (facilitator signers).
- **EVM Chains**: Always use LOWER() for address comparison. All use the `fact_x402_evm_txns` macro.
- **Sei**: Uses Dune LOGS tables instead of Flipside.

---

## Fraud Detection System

### Detection Methodology

#### Depth-1 Analysis (Direct Funding)
Identifies cases where seller directly funded the buyer:
```
Seller Wallet → Direct Transfer → Buyer Wallet → X402 Transaction
```

#### Depth-2 Analysis (Intermediary Funding)
Identifies cases using an intermediary (excluding known bridges/exchanges):
```
Seller Wallet → Intermediary → Buyer Wallet → X402 Transaction
```

### Exclusion List

Known legitimate intermediaries are excluded from depth-2 analysis:
- Bridge contracts (Circle CCTP, Wormhole, etc.)
- Exchange wallets (Coinbase, Binance, etc.)
- Token minter contracts

Stored in: `dim_x402_excluded_intermediaries` (seed file)

### Fraud Flags

```sql
-- In fact_x402_all_txns:
circular_txn_flag     -- 1 if buyer in seller_address array
funded_by_seller_flag -- 1 if (buyer, seller) pair in funded_pairs
fraud_flag            -- 1 if either flag is true
```

---

## Facilitators

### What Are Facilitators?

Facilitators are entities that process X402 transactions on behalf of users. They:
- Sign and submit transactions
- Handle token approvals
- Manage payment routing

### Source Priority System

```
1. x402scan repo (priority 0) - Official, highest trust
2. x402.watch (priority 1) - Community-sourced
3. Manual seed (priority 2) - Artemis-curated
4. Unlabeled (priority 3) - Discovered but unattributed
```

Deduplication: Keep highest-priority source per (chain, address) pair.

### Major Facilitators

| Facilitator | Chains | Notes |
|-------------|--------|-------|
| Polygon Labs | Polygon | Dominant on Polygon |
| PayAI | Solana, Base, Polygon | Multi-chain presence |
| Coinbase CDP | Base | Growing rapidly |
| thirdweb | Arbitrum | Dev tooling focus |
| X402rs | Avalanche, Sei | Rust implementation |

---

## Adding New Chains

Use the `/add-x402-chain` skill command. For EVM chains, you now only need to:

1. **Create the fact table model** using the macro:
   ```sql
   {{ config(...) }}
   {{ fact_x402_evm_txns(
       chain='<new_chain>',
       facilitator_chains=['<new_chain>'],
       launch_date='<launch_date>',
       events_config={...},
       transactions_config={...},
       token_transfers_config={...},
       token_prices_model='int_x402_token_prices_<new_chain>',
       token_metadata_config={...}
   ) }}
   ```

2. **Create intermediate models** (token_prices, funded_pairs, etc.)

3. **Add facilitators to seed files**

4. **Update union models** (addresses, funded_pairs, all_txns)

5. **Backfill** with `--vars '{"backfill_date": "<launch_date>"}'`

---

## Operational Procedures

### Adding a New Facilitator

```bash
# 1. Add to seed file
echo "facilitator_name,chain,facilitator_address" >> seeds/dim_x402_manual_facilitators.csv

# 2. Load seed
cd dbt && source syncenv
dbt seed -s dim_x402_manual_facilitators

# 3. Rebuild facilitator dimension
dbt build -s dim_x402_facilitators

# 4. Backfill transactions (if historical data needed)
dbt build -s fact_x402_<chain>_txns --vars '{"backfill_date": "YYYY-MM-DD"}'
```

### Backfill Variables

```bash
# Single date backfill
dbt build -s fact_x402_base_txns --vars '{"backfill_date": "2025-05-01"}'

# Chain-specific backfill (for all_txns)
dbt build -s fact_x402_all_txns --vars '{"backfill_chains": ["base", "polygon"]}'

# Date range backfill
dbt build -s model --vars '{"backfill_start_date": "2025-01-01", "backfill_end_date": "2025-03-01"}'
```

### DBT Configuration

| Setting | Value |
|---------|-------|
| Primary Warehouse | X402 |
| Medium Warehouse | X402_MD |
| Small Warehouse | X402_SM |
| Database | X402 |
| Incremental Strategy | Merge with 3-5 day lookback |
| Clustering | [date, chain] |

---

## Related Files

- `models/staging/x402/` - All x402 staging models
- `models/projects/x402/` - Downstream metrics models
- `macros/x402/fact_x402_evm_txns.sql` - EVM chain macro
- `seeds/dim_x402_manual_facilitators.csv` - Facilitator registry
- `seeds/dim_x402_unlabeled_facilitators.csv` - Unlabeled facilitators
- `seeds/dim_x402_excluded_intermediaries.csv` - Wash trading exclusions

## Related PRs

- PR #2931: X402 funding detection optimization
- PR #3025: Unlabeled facilitators implementation
- PR #3065: EVM chain support (Arbitrum, Avalanche, BSC, Sei)
- PR #3088: Job fixes (NULL type, self-dealing filter)
- PR #3114: Filter unlabeled facilitators from metrics
- PR #3123: Add missing Coinbase facilitators
- PR #3342: Facilitator filtering fix (INNER → LEFT JOIN)
- PR #3344: Refactor EVM chains to use macro

---

*Last updated: March 2026*
