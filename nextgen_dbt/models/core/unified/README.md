# CORE.UNIFIED: Cross-VM Unified Outputs

**Database:** `CORE`  
**Schema:** `UNIFIED`  
**Purpose:** Cross-VM unified outputs combining VM-specific processed tables

---

## ⚠️ Production Status

**NOT IN PRODUCTION YET** - These cross-VM unified output tables are currently disabled (`enabled=false`) and are placeholders for future cross-VM analytics.

**Current Production Approach:**
1. **VM-Specific Outputs**: Create outputs by VM type (`core/evm/`, `core/movevm/`, etc.)
2. **Combine Outputs**: Union VM-specific outputs in `core/unified/` when schemas align
3. **App-Specific Models**: Send combined outputs to app-specific, stablecoin-specific models

**Future Implementation:**
These models will become UNION ALLs of VM-specific outputs from `core/<vm>/`:
- `fact_transfers` = UNION ALL of `fact_evm_transfers` + `fact_movevm_transfers` + `fact_hypercore_transfers`
- `fact_token_transfers` = UNION ALL of `fact_evm_token_transfers` + `fact_movevm_token_transfers` + etc.
- Similar pattern for all other models

**Why This Approach:**
- VM-specific outputs allow independent scaling by VM type
- Combining outputs provides more flexibility than unified base tables
- App-specific models consume from combined outputs, not unified base tables
- No need to standardize schemas across VMs at the base table level

---

## Overview

The `core/unified/` folder contains cross-VM unified output tables that combine VM-specific processed tables. **Currently disabled**, these models will become UNION ALLs of VM-specific outputs from `core/<vm>/` when multiple VM types are implemented.

**Key Principle**: Process unified data once per VM type in `core/<vm>/`, then combine across VMs in `core/unified/` for cross-VM analytics.

---

## Data Flow

**⚠️ Current Production Approach (Not Using Unified Tables):**
```
GOLD.<CHAIN> (per-chain Gold tables)
  ↓ UNION ALL (by VM type)
chains/<vm>/all/ (fact_evm_*, fact_movevm_*, etc.)
  ↓ Transformations/Processing (by VM type)
core/<vm>/ (fact_evm_*, fact_movevm_*, etc.)
  ↓ UNION ALL (combine VM-specific outputs)
core/unified/ (fact_*, no VM prefix)  ⚠️ NOT IN PRODUCTION YET
  ↓ App-Specific Models
outputs/stablecoins/ (stablecoin-specific models)
outputs/apps/ (app-specific models)
```

**Future Implementation:**
When multiple VM types are implemented, `core/unified/` models will become UNION ALLs:
```sql
-- Example: core/unified/fact_transfers.sql (future)
select * from {{ ref("fact_evm_transfers") }}  -- from core/evm/
union all
select * from {{ ref("fact_movevm_transfers") }}  -- from core/movevm/
union all
select * from {{ ref("fact_hypercore_transfers") }}  -- from core/hypercore/
```

---

## Tables

**⚠️ All models are currently disabled (`enabled=false`) and will become UNION ALLs of VM-specific outputs.**

### Decoded Events
- **`fact_decoded_events`** - Cross-VM decoded event logs
  - **Future Input**: `fact_evm_decoded_events` + `fact_movevm_decoded_events` + etc. (from `core/<vm>/`)
  - **Future Operations**: UNION ALL of VM-specific decoded events
  - **Purpose**: Single table for all cross-VM decoded events

### Transfers
- **`fact_token_transfers`** - Cross-VM token transfers
  - **Future Input**: `fact_evm_token_transfers` + `fact_movevm_token_transfers` + etc. (from `core/<vm>/`)
  - **Future Operations**: UNION ALL of VM-specific token transfers
  - **Purpose**: Single table for all cross-VM token transfers

- **`fact_native_transfers`** - Cross-VM native token transfers
  - **Future Input**: `fact_evm_native_transfers` + `fact_movevm_native_transfers` + etc. (from `core/<vm>/`)
  - **Future Operations**: UNION ALL of VM-specific native transfers
  - **Purpose**: Single table for all cross-VM native transfers

- **`fact_transfers`** - All cross-VM transfers (token + native)
  - **Future Input**: `fact_evm_transfers` + `fact_movevm_transfers` + etc. (from `core/<vm>/`)
  - **Future Operations**: UNION ALL of VM-specific transfers
  - **Purpose**: Single unified view of all transfer activity across all VM types

### Address Flows & Balances
- **`fact_address_credits`** - Cross-VM address credit flows (inbound transfers)
  - **Future Input**: `fact_evm_address_credits` + `fact_movevm_address_credits` + etc. (from `core/<vm>/`)
  - **Future Operations**: UNION ALL of VM-specific address credits
  - **Purpose**: Track all inbound value flows to addresses across all VM types

- **`fact_address_debits`** - Cross-VM address debit flows (outbound transfers)
  - **Future Input**: `fact_evm_address_debits` + `fact_movevm_address_debits` + etc. (from `core/<vm>/`)
  - **Future Operations**: UNION ALL of VM-specific address debits
  - **Purpose**: Track all outbound value flows from addresses across all VM types

- **`agg_address_balances`** - Cross-VM address token balances over time (AGGREGATE/DERIVED)
  - **Future Input**: `agg_evm_address_balances` + `agg_movevm_address_balances` + etc. (from `core/<vm>/`)
  - **Future Operations**: UNION ALL of VM-specific address balances
  - **Purpose**: Time-series balance tracking for addresses across all VM types
  - **Note**: This is an aggregate table (derived via window functions), not a transactional fact

---

## Benefits (When Enabled)

### ✅ Independent Scaling by VM Type
- Each VM type has its own outputs (`core/evm/`, `core/movevm/`)
- No cross-VM schema alignment required at base table level
- VM-specific logic can be optimized independently

### ✅ Flexible Output Combination
- Combine outputs in `core/unified/` when schemas align
- App-specific models consume from combined outputs
- More flexible than requiring unified base tables

### ✅ Clear Separation of Concerns
- VM-specific processing in `core/evm/`, `core/movevm/`
- Combined processing in `core/unified/`
- App-specific logic in `outputs/stablecoins/`, `outputs/apps/`

### ✅ Future: True Cross-VM Analytics
- Single table for all blockchain data across all VM types
- No manual UNION ALL needed in queries
- Easy cross-VM comparisons

---

## Usage Examples (Future - When Enabled)

### Cross-VM Token Transfer Volume
```sql
-- Single table query (no manual UNION ALL needed)
-- Join to dim_chains to get chain name
SELECT 
    c.chain,
    DATE_TRUNC('day', t.block_timestamp) AS date,
    COUNT(*) AS transfer_count,
    SUM(t.amount_usd) AS total_volume_usd
FROM CORE.UNIFIED.fact_token_transfers t
INNER JOIN GOLD.CHAINS_METADATA.dim_chains c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE t.block_timestamp >= '2024-01-01'
GROUP BY 1, 2
ORDER BY 1, 2
```

### Cross-VM Address Balance
```sql
-- Find total token balance across all VM types
SELECT 
    b.address,
    b.contract_address,
    c.chain,
    SUM(b.balance_native) AS total_balance_native,
    SUM(b.balance_usd) AS total_balance_usd
FROM CORE.UNIFIED.agg_address_balances b
INNER JOIN GOLD.CHAINS_METADATA.dim_chains c
    ON b.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE b.block_timestamp = (
    SELECT MAX(block_timestamp) 
    FROM CORE.UNIFIED.agg_address_balances
)
GROUP BY 1, 2, 3
HAVING total_balance_usd > 1000000
ORDER BY total_balance_usd DESC
```

### Cross-VM Whale Transfers
```sql
-- Find large transfers across all VM types
SELECT 
    c.chain,
    t.from_address,
    t.to_address,
    t.amount_usd,
    t.block_timestamp
FROM CORE.UNIFIED.fact_transfers t
INNER JOIN GOLD.CHAINS_METADATA.dim_chains c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE t.amount_usd > 1000000
  AND t.block_timestamp >= DATEADD('day', -7, CURRENT_TIMESTAMP())
ORDER BY t.amount_usd DESC
```

---

## Implementation Status

**Current Status**: ⚠️ **DISABLED** (`enabled=false` in all models) - Placeholders for future cross-VM unification

**Activation Plan:**
1. **Phase 1 (Current)**: VM-specific outputs active (`core/evm/` - ✅ IN PRODUCTION)
2. **Phase 2 (Future)**: Add MoveVM outputs (`core/movevm/`)
3. **Phase 3 (Future)**: Enable unified folder, update to UNION ALL VM-specific outputs:
   ```sql
   -- Example: core/unified/fact_transfers.sql
   select * from {{ ref("fact_evm_transfers") }}  -- from core/evm/
   union all
   select * from {{ ref("fact_movevm_transfers") }}  -- from core/movevm/
   ```

**Models (All Disabled):**
- ⚠️ `fact_decoded_events` - Will UNION `fact_evm_decoded_events` + `fact_movevm_decoded_events` + etc.
- ⚠️ `fact_token_transfers` - Will UNION `fact_evm_token_transfers` + `fact_movevm_token_transfers` + etc.
- ⚠️ `fact_native_transfers` - Will UNION `fact_evm_native_transfers` + `fact_movevm_native_transfers` + etc.
- ⚠️ `fact_transfers` - Will UNION `fact_evm_transfers` + `fact_movevm_transfers` + etc.
- ⚠️ `fact_address_credits` - Will UNION `fact_evm_address_credits` + `fact_movevm_address_credits` + etc.
- ⚠️ `fact_address_debits` - Will UNION `fact_evm_address_debits` + `fact_movevm_address_debits` + etc.
- ⚠️ `agg_address_balances` - Will UNION `agg_evm_address_balances` + `agg_movevm_address_balances` + etc.

---

## Downstream Consumers (Future - When Enabled)

**OUTPUT Layer**: Should read from `CORE.UNIFIED` for cross-VM aggregations
```sql
-- OUTPUT.STABLECOINS.supply_by_issuer
SELECT 
    contract_address,
    SUM(balance_native) AS total_supply
FROM CORE.UNIFIED.agg_address_balances
WHERE contract_address IN (SELECT address FROM dim_stablecoin_contracts)
GROUP BY contract_address
```

**CUSTOMERS Layer**: Can read from `CORE.UNIFIED` or `CORE.<VM>` depending on granularity needs
```sql
-- CUSTOMERS.HEDGE_FUND_A.cross_vm_whale_transfers
SELECT *
FROM CORE.UNIFIED.fact_transfers
WHERE amount_usd > 1000000
```

**Current Production**: Read from VM-specific outputs (`CORE.EVM`, etc.)

---

## Related Documentation

- [`../evm/README.md`](../evm/README.md) - EVM-specific outputs (IN PRODUCTION)
- [`../../chains/README.md`](../../chains/README.md) - Chains pipeline overview
- [`../../chains/unified/README.md`](../../chains/unified/README.md) - Cross-VM unified base tables (also disabled)
- [`../../chains/evm/ethereum/README.md`](../../chains/evm/ethereum/README.md) - Ethereum-specific implementation details

