# Chain-Derived Outputs

**Purpose:** Final transformations and aggregations operating on unified chain data from the Gold chains layer

**Database:** `GOLD`  
**Schema:** `OUTPUTS_EVM` (current), `OUTPUTS` (future)  
**Upstream:** `chains/<vm>/all/` (VM-specific unified tables from Gold chains layer)

---

## Overview

The `outputs/chain_derived/` folder contains the final transformation layer that operates on unified chain data. These models apply business logic (decoding, joining, aggregating, windowing) to create production-ready analytics tables.

**Key Principle**: Process unified data once per VM type, then combine across VMs for cross-VM analytics.

---

## Folder Structure

```
nextgen_dbt/models/core/
├── evm/                    # EVM framework (ACTIVE)
│   ├── fact_evm_decoded_events.sql
│   ├── fact_evm_token_transfers.sql
│   ├── fact_evm_native_transfers.sql
│   ├── fact_evm_transfers.sql
│   ├── fact_evm_address_balances.sql
│   └── (etc. — full per-chain UNION + decoded extraction surface)
│
├── svm/                    # Solana framework (ACTIVE)
│   ├── fact_svm_stablecoin_transfers.sql
│   └── vw_svm_stablecoin_*_(enriched|labeled).sql
│
├── movevm/                 # MoveVM (Aptos / Sui) framework (ACTIVE)
│   ├── fact_movevm_address_balances.sql
│   ├── fact_movevm_stablecoin_token_transfers.sql
│   └── fact_movevm_token_transfers.sql
│
├── tvm/                    # TON-VM framework (ACTIVE)
│   ├── fact_tvm_address_balances.sql
│   └── vw_tvm_*_(enriched|labeled).sql
│
├── nearvm/                 # NEAR framework (ACTIVE)
│   ├── fact_nearvm_stablecoin_token_transfers.sql
│   └── vw_nearvm_stablecoin_*_(enriched|labeled).sql
│
├── xrpl/                   # XRPL framework (ACTIVE)
│   ├── fact_xrpl_stablecoin_token_transfers.sql
│   └── vw_xrpl_stablecoin_*_(enriched|labeled).sql
│
└── hypercore/              # Hypercore framework (PLACEHOLDER)
    └── PLACEHOLDER.md
```

(Active framework count + surface shape evolves; cross-check against `nextgen_dbt/models/core/` on disk when the exact set matters. Cross-VM `unified/` outputs are not currently materialized — the per-VM tables remain the consumer-facing surface.)

---

## Data Flow

### Current Implementation (VM-Specific)

```
GOLD.<CHAIN> (per-chain Gold tables)
  ↓ UNION ALL
GOLD.UNIFIED (VM-specific unified: chains/evm/all/fact_evm_*)
  ↓ Transformations/Processing
GOLD.OUTPUTS_EVM (VM-specific outputs: outputs/chain_derived/evm/fact_evm_*)
  ↓ (Future: UNION ALL across VMs)
GOLD.OUTPUTS (Cross-VM outputs: outputs/chain_derived/unified/fact_*)
```

**Current State:**
- ✅ **Per-VM frameworks active**: `evm`, `svm`, `movevm`, `tvm`, `nearvm`, `xrpl` ship live `fact_*` + `vw_*` models per VM. Each framework's models consume per-chain Gold tables and produce VM-scoped outputs (transfers, balances, decoded events).
- 🚧 **`hypercore` placeholder**: Scaffolding only — no live models yet.
- ❌ **Cross-VM unified outputs**: Not currently materialized. Per-VM tables are the consumer-facing surface; cross-VM aggregation happens in `models/metrics/cubes/` via per-VM cube + UNION pattern (see `cubes/__per_vm_cubes_design.md`).

**Upstream Dependencies:**
- `fact_evm_decoded_events` → `chains/evm/all/fact_evm_events`
- `fact_evm_token_transfers` → `fact_evm_decoded_events`
- `fact_evm_native_transfers` → `chains/evm/all/fact_evm_transactions` + `fact_evm_traces`
- `fact_evm_transfers` → `fact_evm_token_transfers` + `fact_evm_native_transfers`
- `fact_evm_address_credits` → `fact_evm_transfers`
- `fact_evm_address_debits` → `fact_evm_transfers`
- `agg_evm_address_balances` → `fact_evm_address_credits` + `fact_evm_address_debits`

---

## Current Implementation: VM-Specific Processing

### EVM Outputs (`outputs/chain_derived/evm/`)

**Status:** ✅ **ACTIVE** - Production-ready

**Models:**
1. **`fact_evm_decoded_events`** - Decoded EVM event logs with event dimension
   - **Input**: `chains/evm/all/fact_evm_events`
   - **Operations**: Join to `dim_events_silver`, decode event logs, add `is_token_transfer` flag
   - **Purpose**: Provide decoded event data for all EVM chains

2. **`fact_evm_token_transfers`** - ERC-20 token transfers + USDT Issue/Redeem standardization
   - **Input**: `fact_evm_decoded_events`
   - **Operations**: Filter `is_token_transfer`, join to pricing, normalize amounts, add `is_mint`/`is_burn` flags
   - **Purpose**: Single table for all cross-chain EVM token transfers

3. **`fact_evm_native_transfers`** - Native token (ETH, AVAX, etc.) transfers
   - **Input**: `chains/evm/all/fact_evm_transactions` + `fact_evm_traces`
   - **Operations**: Extract native transfers from traces/transactions/gas fees, join to pricing
   - **Purpose**: Single table for all cross-chain EVM native transfers

4. **`fact_evm_transfers`** - All EVM transfers (token + native)
   - **Input**: `fact_evm_token_transfers` + `fact_evm_native_transfers`
   - **Operations**: UNION ALL of token and native transfers
   - **Purpose**: Unified view of all transfer activity across EVM chains

5. **`fact_evm_address_credits`** - Address credit flows (inbound transfers)
   - **Input**: `fact_evm_transfers`
   - **Operations**: Filter for `is_valid_to_address`, aggregate by address
   - **Purpose**: Track all inbound value flows to addresses across EVM chains

6. **`fact_evm_address_debits`** - Address debit flows (outbound transfers)
   - **Input**: `fact_evm_transfers`
   - **Operations**: Filter for `is_valid_from_address`, negate amounts, aggregate by address
   - **Purpose**: Track all outbound value flows from addresses across EVM chains

7. **`agg_evm_address_balances`** - Address token balances over time
   - **Input**: `fact_evm_address_credits` + `fact_evm_address_debits`
   - **Operations**: Windowed sum of credits - debits by address, token, chain
   - **Purpose**: Time-series balance tracking for addresses across all EVM chains

**Key Features:**
- ✅ Operates on unified EVM data (`fact_evm_*` from `chains/evm/all/`)
- ✅ Single execution per VM type (not per chain)
- ✅ Automatic inclusion of new EVM chains (when added to `chains/evm/all/`)
- ✅ Includes `artemis_chain_id` and `vm_type` for cross-chain queries
- ✅ Centralized address validation and balance validity flags

---

## Future State: Cross-VM Unified Processing

### Near-Term Implementation (Phase 2)

**Approach:** UNION ALL of VM-specific outputs

```
GOLD.OUTPUTS_EVM (fact_evm_*)
  ↓ UNION ALL
GOLD.OUTPUTS_MOVEVM (fact_movevm_*)
  ↓ UNION ALL
GOLD.OUTPUTS_SVM (fact_svm_*)
  ↓
GOLD.OUTPUTS (fact_* - cross-VM unified)
```

**Implementation:**
- Enable `outputs/chain_derived/unified/` models
- Update to UNION ALL VM-specific outputs:
  ```sql
  -- outputs/chain_derived/unified/fact_transfers.sql
  select * from {{ ref("fact_evm_token_transfers") }}
  union all
  select * from {{ ref("fact_evm_native_transfers") }}
  union all
  select * from {{ ref("fact_movevm_transfers") }}
  union all
  select * from {{ ref("fact_svm_stablecoin_transfers") }}
  ```
- **Benefits:**
  - ✅ Leverages existing VM-specific processing
  - ✅ No need to standardize schemas across VMs upfront
  - ✅ Can enable incrementally as VMs are added
  - ✅ Simpler migration path

**Timeline:** When MoveVM or other VM outputs are ready

---

### Long-Term Implementation (Phase 3+)

**Approach:** Fully global combined Gold chains dataset

```
GOLD.UNIFIED (fact_events, fact_transactions, fact_traces - ALL chains, ALL VMs)
  ↓ Single transformation job
GOLD.OUTPUTS (fact_token_transfers, fact_native_transfers - ALL chains, ALL VMs)
```

**Implementation:**
- Standardize schemas across all VMs in `chains/unified/`
- Single `fact_events` table contains events for ALL chains across ALL VMs
- Single `fact_token_transfers` job processes everything at once
- **Benefits:**
  - ✅ True single source of truth
  - ✅ One transformation logic for all VMs
  - ✅ Most efficient processing (no per-VM duplication)
  - ✅ Simplest query patterns

**Requirements:**
- Complete schema alignment across all VM types
- Standardized event/trace/transaction formats
- Unified decoding logic across VMs

**Timeline:** After schema standardization across all VMs is complete

---

## Unified Folder Status

**Current Status:** ❌ **DISABLED** (`enabled=false` in all models)

**Location:** `outputs/chain_derived/unified/`

**Models:**
- `fact_decoded_events.sql`
- `fact_token_transfers.sql`
- `fact_native_transfers.sql`
- `fact_transfers.sql`
- `fact_address_credits.sql`
- `fact_address_debits.sql`
- `agg_address_balances.sql`

**Why Disabled:**
- Currently references models that don't exist (would need `fact_decoded_events` from unified layer)
- Waiting for either:
  1. **Near-term**: VM-specific outputs to be ready for UNION ALL
  2. **Long-term**: Fully global unified Gold chains dataset

**Activation Plan:**
1. **Phase 2 (Near-term)**: Update to UNION ALL VM-specific outputs
   ```sql
   -- Example: fact_transfers.sql
   select * from {{ ref("fact_evm_token_transfers") }}
   union all
   select * from {{ ref("fact_evm_native_transfers") }}
   union all
   select * from {{ ref("fact_movevm_transfers") }}
   ```
2. **Phase 3 (Long-term)**: Refactor to use fully global unified Gold chains dataset
   ```sql
   -- Example: fact_token_transfers.sql
   -- Operates on chains/unified/fact_events (ALL chains, ALL VMs)
   ```

---

## Schema Requirements

### Required Columns (All Models)

All models **must** include:
- `artemis_chain_id` - Immutable chain identifier (PK/FK to `dim_chains`)
- `vm_type` - VM type identifier (e.g., 'evm', 'movevm', 'svm')
- `block_number`, `block_timestamp`, `block_date` - Block context
- `transaction_hash`, `transaction_index` - Transaction context
- `event_index`, `trace_index` - Event/trace context (where applicable)

### Standard Patterns

**Transfers Tables:**
- `from_address_raw`, `to_address_raw` - Source addresses
- `contract_address` - Token contract (or synthetic native address)
- `amount_raw`, `amount_native`, `amount_usd` - Amount fields
- `token_symbol` - Token symbol
- `transfer_type` - 'token' or 'native'
- `is_mint`, `is_burn` - Transfer type flags

**Address Balance Tables:**
- `address` - Address identifier
- `balance_raw`, `balance_native`, `balance_usd` - Balance fields
- `is_valid_for_balances` - Validity flag

---

## Usage Examples

### Cross-Chain EVM Token Transfer Volume
```sql
-- Single table query (no manual UNION ALL needed)
SELECT 
    c.chain,
    DATE_TRUNC('day', t.block_timestamp) AS date,
    COUNT(*) AS transfer_count,
    SUM(t.amount_usd) AS total_volume_usd
FROM GOLD.OUTPUTS_EVM.fact_evm_token_transfers t
INNER JOIN GOLD.CHAINS_METADATA.chains c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE t.block_timestamp >= '2024-01-01'
GROUP BY 1, 2
ORDER BY 1, 2
```

### Cross-Chain Address Balance
```sql
-- Find total token balance across all EVM chains
SELECT 
    b.address,
    b.contract_address,
    c.chain,
    SUM(b.balance_native) AS total_balance_native,
    SUM(b.balance_usd) AS total_balance_usd
FROM GOLD.OUTPUTS_EVM.agg_evm_address_balances b
INNER JOIN GOLD.CHAINS_METADATA.chains c
    ON b.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE b.block_timestamp = (
    SELECT MAX(block_timestamp) 
    FROM GOLD.OUTPUTS_EVM.agg_evm_address_balances
)
GROUP BY 1, 2, 3
HAVING total_balance_usd > 1000000
ORDER BY total_balance_usd DESC
```

### Cross-Chain Whale Transfers
```sql
-- Find large transfers across all EVM chains
SELECT 
    c.chain,
    t.from_address_raw,
    t.to_address_raw,
    t.amount_usd,
    t.block_timestamp
FROM GOLD.OUTPUTS_EVM.fact_evm_transfers t
INNER JOIN GOLD.CHAINS_METADATA.chains c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE t.amount_usd > 1000000
  AND t.block_timestamp >= DATEADD('day', -7, CURRENT_TIMESTAMP())
ORDER BY t.amount_usd DESC
```

---

## Benefits

### ✅ Efficiency
- **Single execution per VM**: Process all chains within a VM type once
- **Automatic chain inclusion**: New chains automatically included when added to unified layer
- **Optimized joins**: Single pricing join across all chains

### ✅ Maintainability
- **One place to update**: Transfer logic, balance logic all in one place per VM
- **Easier debugging**: Single source of truth for all VM-specific processing
- **Simpler testing**: Test transformations once per VM, not per chain

### ✅ Scalability
- **Adding new chain**: Just add to `chains/<vm>/all/` - outputs automatically include it
- **Adding new VM**: Create `outputs/chain_derived/<vm>/` folder, then UNION in unified
- **No per-chain duplication**: No need to replicate transformation logic per chain

### ✅ Schema Consistency
- **Unified base tables guarantee alignment**: Base tables from `chains/<vm>/all/` enforce schema
- **Standardized outputs**: All VM-specific outputs follow same patterns
- **Cross-VM ready**: When unified is enabled, schemas align for UNION ALL

---

## Migration Path

### Current → Near-Term (Phase 2)
1. ✅ EVM outputs active (`fact_evm_*`)
2. 📋 Add MoveVM outputs (`fact_movevm_*`)
3. 📋 Add SVM outputs (`fact_svm_*`)
4. 📋 Enable unified folder, update to UNION ALL VM-specific outputs

### Near-Term → Long-Term (Phase 3+)
1. 📋 Standardize schemas in `chains/unified/` across all VMs
2. 📋 Refactor unified outputs to use fully global Gold chains dataset
3. 📋 Deprecate VM-specific outputs (or keep for VM-specific optimizations)

---

## Related Documentation

- [`../../chains/README.md`](../../chains/README.md) - Chains pipeline overview
- [`../../chains/evm/all/`](../../chains/evm/all/) - EVM unified base tables
- [`../../chains/unified/README.md`](../../chains/unified/README.md) - Cross-VM unified base tables
- [`../../dimensions/chains/README.md`](../../dimensions/chains/README.md) - Chains dimension table
- [`unified/README.md`](./unified/README.md) - Unified outputs (disabled, future state)

