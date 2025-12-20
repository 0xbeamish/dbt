# GOLD.UNIFIED: Processed EVM Tables

**Database:** `GOLD`  
**Schema:** `UNIFIED`  
**Purpose:** Cross-chain transformations and combinations operating on unified base tables

---

## Overview

The `processed/evm/` folder contains transformation and combination operations that operate on unified base tables from `unified/evm/`. These models apply business logic (decoding, joining, aggregating, windowing) once on unified cross-chain data, rather than duplicating logic per chain.

**Key Principle**: All EVM chains share the same transformation logic, so we standardize base tables first (via UNION ALL in `unified/evm/`), then apply transformations once on the unified dataset.

---

## Data Flow

```
GOLD.<CHAIN> (per-chain Gold tables)
  ↓ UNION ALL
GOLD.UNIFIED (unified base tables in unified/evm/)
  ↓ Transformations/Processing
GOLD.UNIFIED (processed tables in processed/evm/)
  ↓ Aggregations/Metrics
OUTPUT (business logic)
```

---

## Tables

### Decoded Events
- **`fact_decoded_events`** - Decoded EVM event logs with Artemis event dimension
  - **Input**: `fact_evm_events` (unified base table from `unified/evm/`)
  - **Operations**: Join to event dimension, decode event logs via UDF
  - **Purpose**: Provide decoded event data for all EVM chains in one table

### Transfers
- **`fact_token_transfers`** - ERC-20 token transfers across all EVM chains
  - **Input**: `fact_decoded_events` (processed)
  - **Operations**: Filter Transfer events, join to pricing, normalize amounts
  - **Purpose**: Single table for all cross-chain token transfers

- **`fact_native_transfers`** - Native token (ETH, AVAX, etc.) transfers
  - **Input**: `fact_evm_transactions` + `fact_evm_traces` (unified base tables from `unified/evm/`)
  - **Operations**: Extract native transfers from transactions/traces, join to pricing
  - **Purpose**: Single table for all cross-chain native transfers

- **`fact_transfers`** - All transfers (token + native)
  - **Input**: `fact_token_transfers` + `fact_native_transfers` (processed)
  - **Operations**: UNION ALL of token and native transfers
  - **Purpose**: Single unified view of all transfer activity across EVM chains

### Address Flows & Balances
- **`fact_address_credits`** - Address credit flows (inbound transfers)
  - **Input**: `fact_transfers` (processed)
  - **Operations**: Filter for `to_address`, aggregate by address
  - **Purpose**: Track all inbound value flows to addresses across chains

- **`fact_address_debits`** - Address debit flows (outbound transfers)
  - **Input**: `fact_transfers` (processed)
  - **Operations**: Filter for `from_address`, aggregate by address
  - **Purpose**: Track all outbound value flows from addresses across chains

- **`agg_address_balances`** - Address token balances over time (AGGREGATE/DERIVED)
  - **Input**: `fact_address_credits` + `fact_address_debits` (processed)
  - **Operations**: Windowed sum of credits - debits by address, token, chain
  - **Purpose**: Time-series balance tracking for addresses across all EVM chains
  - **Note**: This is an aggregate table (derived via window functions), not a transactional fact

---

## Benefits

### ✅ Efficiency
- **Single execution**: Decode events once for all chains vs. once per chain
- **Single pricing join**: One pricing lookup across all EVM chains
- **Better window performance**: Address balance calculations work better on unified data

### ✅ Maintainability
- **One place to update**: Decode logic, transfer logic, balance logic all in one place
- **Easier debugging**: Single source of truth for all EVM combination operations
- **Simpler testing**: Test transformations once, not per-chain

### ✅ Scalability
- **Adding new chain**: Just add to base table UNION in `unified/evm/`
- **Automatic inclusion**: Processed tables automatically include new chain
- **No per-chain duplication**: No need to replicate transformation logic per chain

### ✅ Schema Consistency
- **Unified base tables guarantee alignment**: Base tables from `unified/evm/` already enforce schema
- **No per-chain validation needed**: Combination operations don't need to validate schema per chain
- **Single source of truth**: One schema contract for all EVM processing logic

---

## Usage Examples

### Cross-Chain Token Transfer Volume
```sql
-- Single table query (no manual UNION ALL needed)
SELECT 
    chain,
    DATE_TRUNC('day', block_timestamp) AS date,
    COUNT(*) AS transfer_count,
    SUM(amount_usd) AS total_volume_usd
FROM GOLD.UNIFIED.fact_token_transfers
WHERE block_timestamp >= '2024-01-01'
GROUP BY 1, 2
ORDER BY 1, 2
```

### Cross-Chain Address Balance
```sql
-- Find total token balance across all EVM chains
SELECT 
    address,
    contract_address,
    SUM(balance_native) AS total_balance_native,
    SUM(balance_usd) AS total_balance_usd
FROM GOLD.UNIFIED.agg_address_balances
WHERE block_timestamp = (
    SELECT MAX(block_timestamp) 
    FROM GOLD.UNIFIED.agg_address_balances
)
GROUP BY 1, 2
HAVING total_balance_usd > 1000000
ORDER BY total_balance_usd DESC
```

### Cross-Chain Whale Transfers
```sql
-- Find large transfers across all EVM chains
SELECT *
FROM GOLD.UNIFIED.fact_transfers
WHERE amount_usd > 1000000
  AND block_timestamp >= DATEADD('day', -7, CURRENT_TIMESTAMP())
ORDER BY amount_usd DESC
```

---

## Implementation Status

**Current Status**: Models defined, implementation in progress

**Planned Models**:
- ✅ Structure defined
- 🔄 `fact_decoded_events` - In progress
- 📋 `fact_token_transfers` - Planned
- 📋 `fact_native_transfers` - Planned
- 📋 `fact_transfers` - Planned
- 📋 `fact_address_credits` - Planned
- 📋 `fact_address_debits` - Planned
- 📋 `agg_address_balances` - Planned

---

## Downstream Consumers

**OUTPUT Layer**: Should read from `GOLD.UNIFIED` for cross-chain aggregations
```sql
-- OUTPUT.STABLECOINS.supply_by_issuer
SELECT 
    issuer,
    SUM(balance_native) AS total_supply
FROM GOLD.UNIFIED.agg_address_balances
WHERE contract_address IN (SELECT address FROM dim_stablecoin_contracts)
GROUP BY issuer
```

**CUSTOMERS Layer**: Can read from `GOLD.UNIFIED` or `GOLD.<CHAIN>` depending on granularity needs
```sql
-- CUSTOMERS.HEDGE_FUND_A.cross_chain_whale_transfers
SELECT *
FROM GOLD.UNIFIED.fact_transfers
WHERE amount_usd > 1000000
```

---

## Related Documentation

- [`../unified/evm/README.md`](../../unified/evm/README.md) - Unified base tables (UNION ALL operations)
- [`ARCHITECTURE_EVALUATION.md`](./ARCHITECTURE_EVALUATION.md) - Detailed architecture evaluation
- [`../../chains/ethereum/README.md`](../../chains/ethereum/README.md) - Ethereum-specific implementation details

