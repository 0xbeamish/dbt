# GOLD.UNIFIED: Cross-VM Unified Tables

**Database:** `GOLD`  
**Schema:** `UNIFIED`  
**Purpose:** Master union tables combining all VM types (EVM, MoveVM, Hypercore, etc.)

---

## ⚠️ Production Status

**NOT IN PRODUCTION YET** - These cross-VM unified tables are placeholders for future cross-VM analytics.

**Current Approach:**
1. **VM-Specific Outputs First**: Create outputs by VM type (`outputs/evm/`, `outputs/movevm/`, etc.)
2. **Combine Outputs**: Union VM-specific outputs in `outputs/all/` when schemas align
3. **App-Specific Models**: Send combined outputs to app-specific, stablecoin-specific, etc. models

**Rationale:**
- Cross-VM schema alignment is complex and may not be feasible for all use cases
- VM-specific outputs allow us to scale models by VM type independently
- Combining outputs (rather than unified base tables) provides more flexibility
- App-specific models can consume from combined outputs without needing cross-VM unified base tables

**Future Consideration:**
These unified base tables may be used for simple cross-VM queries, but the primary path is: VM-specific outputs → Combined outputs → App-specific models.

---

## Overview

The `chains/unified/` folder contains master union tables that combine all VM-specific unified tables into single cross-VM datasets. These tables have **no VM prefix** in their names (e.g., `fact_transactions`, not `fact_evm_transactions`), enabling true cross-VM analytics and processing.

**Phase 1 Status:** EVM only (placeholder - not in production)  
**Phase 2+:** Will expand to include MoveVM (Sui, Aptos), Hypercore, and other VM types

---

## Architecture

### Data Flow

**⚠️ Current Production Approach (Not Using Unified Tables):**
```
GOLD.<CHAIN> (per-chain Gold tables)
  ↓ UNION ALL (by VM type)
chains/evm/all/ (fact_evm_*)
  ↓ Transformations/Processing
core/evm/ (fact_evm_decoded_events, fact_evm_transfers, etc.)
  ↓ UNION ALL (combine outputs)
core/unified/ (fact_transfers_unified, agg_address_balances_unified, etc.)
  ↓ App-Specific Models
outputs/stablecoins/ (stablecoin-specific models)
outputs/apps/ (app-specific models)
```

**Future: Direct Unified Table Usage (If Feasible):**
```
GOLD.<CHAIN> (per-chain Gold tables)
  ↓ UNION ALL (by VM type)
GOLD.UNIFIED (unified by VM: fact_evm_*, fact_movevm_*, etc.)
  ↓ UNION ALL (all VMs)
GOLD.UNIFIED (unified all: fact_*, no VM name)  ⚠️ NOT IN PRODUCTION
  ↓ Transformations/Processing
GOLD.UNIFIED (processed all: fact_transfers, agg_address_balances, etc.)
  ↓ Aggregations/Metrics
OUTPUT (business logic)
```

### Folder Structure

**⚠️ Note:** The `chains/unified/` folder contains placeholders for future cross-VM analytics. Current production uses VM-specific outputs instead.

```
models/
├── chains/
│   ├── evm/all/          # EVM union operations (IN PRODUCTION)
│   │   ├── fact_evm_blocks.sql
│   │   ├── fact_evm_transactions.sql
│   │   ├── fact_evm_events.sql
│   │   └── fact_evm_traces.sql
│   └── unified/          # Cross-VM unified (⚠️ NOT IN PRODUCTION - Placeholder)
│       ├── fact_blocks.sql           # UNION ALL of fact_evm_blocks, fact_movevm_blocks, etc.
│       ├── fact_transactions.sql     # UNION ALL of fact_evm_transactions, fact_movevm_transactions, etc.
│       ├── fact_events.sql           # UNION ALL of fact_evm_events, fact_movevm_events, etc.
│       └── fact_traces.sql           # UNION ALL of fact_evm_traces, fact_movevm_traces, etc. (if applicable)
│
└── core/
    ├── evm/              # EVM-specific outputs (IN PRODUCTION)
    │   ├── fact_evm_decoded_events.sql
    │   ├── fact_evm_transfers.sql
    │   └── ...
    ├── movevm/           # MoveVM-specific outputs (FUTURE)
    │   └── ...
    └── unified/          # Combined outputs (FUTURE)
        ├── fact_transfers_unified.sql  # UNION ALL of evm + movevm outputs
        └── ...
```

---

## Tables

### Base Tables

1. **`fact_blocks`** - Block data across all VM types
   - **Input**: `fact_evm_blocks`, `fact_movevm_blocks`, `fact_hypercore_blocks`, etc.
   - **Unique Key**: `["block_number", "artemis_chain_id", "vm_type"]`
   - **Purpose**: Single table for all blockchain blocks

2. **`fact_transactions`** - Transaction data across all VM types
   - **Input**: `fact_evm_transactions`, `fact_movevm_transactions`, `fact_hypercore_transactions`, etc.
   - **Unique Key**: `["transaction_hash", "artemis_chain_id", "vm_type"]`
   - **Purpose**: Single table for all blockchain transactions

3. **`fact_events`** - Event logs across all VM types
   - **Input**: `fact_evm_events`, `fact_movevm_events`, `fact_hypercore_events`, etc.
   - **Unique Key**: `["transaction_hash", "event_index", "artemis_chain_id", "vm_type"]`
   - **Purpose**: Single table for all blockchain events

4. **`fact_traces`** - Trace data across all VM types (if applicable)
   - **Input**: `fact_evm_traces`, `fact_movevm_traces`, `fact_hypercore_traces`, etc.
   - **Unique Key**: `["transaction_hash", "trace_index", "artemis_chain_id", "vm_type"]`
   - **Purpose**: Single table for all blockchain traces
   - **Note**: Not all VMs support traces (e.g., MoveVM may not have trace concept)

---

## Schema Contract

**Critical Requirement:** All VM-specific unified tables **must** follow identical schema:

### Required Columns
- `block_number` (integer)
- `block_timestamp` (timestamp)
- `block_date` (date) - computed from block_timestamp for clustering
- `transaction_hash` (string) - for transactions, events, traces
- `transaction_index` (integer) - for transactions, events, traces
- `artemis_chain_id` (string) - immutable chain identifier (PK/FK to dim_chains)
- `vm_type` (string) - VM type identifier (e.g., 'evm', 'movevm', 'hypercore')
- `source_system` (string) - data source (e.g., 'flipside', 'dune', 'sui-indexer')
- `ingested_at` (timestamp) - ingestion timestamp
- `source_row_hash` (string) - row hash for incremental efficiency

**Note**: `chain` and `chain_id` strings are NOT stored in fact tables. Use `artemis_chain_id` for joins to `dim_chains` to get chain metadata (name, symbol, etc.).

### Schema Enforcement

1. **Silver Layer:** Per-VM standardization (enforces schema per VM type)
2. **Gold Layer:** Per-chain validation (enforces schema per chain)
3. **Unified VM Layer:** Schema validation tests (e.g., `fact_evm_*` vs `fact_movevm_*`)
4. **Unified All Layer:** Final schema validation before master union

---

## Usage Examples

### Cross-VM Transaction Volume

```sql
-- Single table query (no manual UNION ALL needed)
-- Join to dim_chains to get chain name
SELECT 
    vm_type,
    c.chain,
    DATE_TRUNC('day', block_timestamp) AS date,
    COUNT(*) AS transaction_count
FROM GOLD.UNIFIED.fact_transactions t  -- Not fact_evm_transactions
INNER JOIN GOLD.CHAINS_METADATA.dim_chains c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE block_timestamp >= '2024-01-01'
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3
```

### Cross-VM Address Activity

```sql
-- Find addresses active across multiple VM types
SELECT 
    from_address AS address,
    COUNT(DISTINCT t.vm_type) AS vm_type_count,
    COUNT(DISTINCT t.artemis_chain_id) AS chain_count,
    ARRAY_AGG(DISTINCT t.vm_type) AS vm_types,
    ARRAY_AGG(DISTINCT c.chain) AS chains
FROM GOLD.UNIFIED.fact_transactions t
INNER JOIN GOLD.CHAINS_METADATA.dim_chains c
    ON t.artemis_chain_id = c.artemis_chain_id
    AND c.is_current = true
WHERE block_timestamp >= '2024-01-01'
GROUP BY address
HAVING vm_type_count > 1
ORDER BY vm_type_count DESC, chain_count DESC
```

### Cross-VM Block Comparison

```sql
-- Compare block production across VM types
SELECT 
    vm_type,
    DATE_TRUNC('hour', block_timestamp) AS hour,
    COUNT(*) AS blocks_per_hour,
    AVG(tx_count) AS avg_tx_per_block
FROM GOLD.UNIFIED.fact_blocks
WHERE block_timestamp >= DATEADD('day', -7, CURRENT_TIMESTAMP())
GROUP BY 1, 2
ORDER BY 1, 2
```

---

## Benefits

### ⚠️ Current Production Approach (VM-Specific Outputs)

**✅ Independent Scaling by VM Type**
- Each VM type has its own outputs (`outputs/evm/`, `outputs/movevm/`)
- No cross-VM schema alignment required at base table level
- VM-specific logic can be optimized independently

**✅ Flexible Output Combination**
- Combine outputs in `outputs/all/` when schemas align
- App-specific models consume from combined outputs
- More flexible than requiring unified base tables

**✅ Clear Separation of Concerns**
- VM-specific processing in `outputs/evm/`, `outputs/movevm/`
- Combined processing in `outputs/all/`
- App-specific logic in `outputs/stablecoins/`, `outputs/apps/`

### Future: Unified Base Tables (If Feasible)

**✅ True Cross-VM Analytics** (Future)
- Single table for all blockchain data
- No manual UNION ALL needed
- Easy cross-VM comparisons

**✅ Simplified Processed Layer** (Future)
- `outputs/all/` can operate on `unified/all/` tables
- Single implementation of transfer logic (not per-VM)
- Single implementation of balance logic (not per-VM)

**✅ Future-Proof** (Future)
- Easy to add new VM types (just add to UNION ALL)
- Processed layer automatically includes new VMs
- No need to update consumer queries

---

## Expansion Plan

### ⚠️ Current Production Approach

**Phase 1: EVM Outputs (Current)**
- ✅ `outputs/evm/` - EVM-specific outputs (fact_evm_decoded_events, fact_evm_transfers, etc.)
- ✅ Scales independently by VM type
- ✅ No cross-VM schema alignment required

**Phase 2: MoveVM Outputs (Future)**
- 📋 `outputs/movevm/` - MoveVM-specific outputs
- 📋 MoveVM-specific transfer logic, decoding, etc.
- 📋 Scales independently

**Phase 3: Combined Outputs (Future)**
- 📋 `outputs/all/` - Combines VM-specific outputs when schemas align
- 📋 Example: `fact_transfers_unified` = UNION ALL of `fact_evm_transfers` + `fact_movevm_transfers`
- 📋 App-specific models consume from combined outputs

**Phase 4: App-Specific Models (Future)**
- 📋 `outputs/stablecoins/` - Stablecoin-specific models (consume from `outputs/all/`)
- 📋 `outputs/apps/` - App-specific models (consume from `outputs/all/`)

### Future: Unified Base Tables (If Feasible)

**Phase 1: EVM Only (Placeholder - Not in Production)**
- ⚠️ `fact_blocks` - EVM only (placeholder)
- ⚠️ `fact_transactions` - EVM only (placeholder)
- ⚠️ `fact_events` - EVM only (placeholder)
- ⚠️ `fact_traces` - EVM only (placeholder)

**Phase 2+: Add More VMs (If Cross-VM Schema Alignment Becomes Feasible)**
```sql
-- fact_transactions.sql (future - if feasible)
select * from {{ ref("fact_evm_transactions") }}
UNION ALL
select * from {{ ref("fact_movevm_transactions") }}
UNION ALL
select * from {{ ref("fact_hypercore_transactions") }}
```

---

## Downstream Consumers

### ⚠️ Current Production Approach (Not Using Unified Tables)

**VM-Specific Outputs → Combined Outputs → App-Specific Models**

```
chains/evm/all/ (fact_evm_*)
  ↓
core/evm/ (fact_evm_decoded_events, fact_evm_transfers, etc.)
  ↓
core/unified/ (combines evm + movevm outputs when schemas align)
  ↓
outputs/stablecoins/ (app-specific models)
outputs/apps/ (app-specific models)
```

**Example:**
```sql
-- core/unified/fact_transfers_unified.sql (future)
-- Combines VM-specific outputs, not unified base tables
select * from {{ ref("fact_evm_transfers") }}  -- from core/evm/
union all
select * from {{ ref("fact_movevm_transfers") }}  -- from core/movevm/
```

### Future: Direct Unified Table Usage (If Feasible)

If cross-VM schema alignment becomes feasible, these unified tables could be used directly:

```sql
-- OUTPUT.STABLECOINS.supply_by_issuer (future)
SELECT 
    contract_address,
    SUM(balance_native) AS total_supply
FROM CORE.UNIFIED.agg_address_balances  -- From core/unified/
WHERE contract_address IN (SELECT address FROM dim_stablecoin_contracts)
GROUP BY contract_address
```

---

## Related Documentation

- [`../evm/README.md`](../evm/README.md) - EVM-specific unified tables
- [`../README.md`](../README.md) - Unified layer overview
- [`../../processed/evm/README.md`](../../processed/evm/README.md) - Processed EVM tables
- [`EVALUATION_CROSS_VM_UNIFICATION.md`](./EVALUATION_CROSS_VM_UNIFICATION.md) - Detailed architecture evaluation

