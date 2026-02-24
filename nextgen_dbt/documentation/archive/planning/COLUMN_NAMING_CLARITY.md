# Column Naming Clarity: Gas Price and Value Field Renaming

## Overview

This document outlines a plan to improve column naming clarity by adding unit suffixes (`_wei`, `_native`) to gas price and value-related fields across the NextGen dbt project. This will make it immediately clear what units each field contains, reducing confusion and potential errors.

**Status:** Future Work - To be implemented in separate PR  
**Priority:** Medium  
**Estimated Impact:** High clarity improvement, medium implementation effort

---

## Problem Statement

Currently, gas price and value fields lack explicit unit indicators in their names, requiring developers to:
1. Read column descriptions to understand units
2. Trace back to Bronze layer transformations to confirm units
3. Risk making incorrect assumptions about units (e.g., assuming `gas_price` is in Gwei when it's actually in Wei)

### Current State

**Gas Price Fields (in Wei after Bronze transformation):**
- `gas_price` - Actually in Wei (1e18), not Gwei
- `effective_gas_price` - Actually in Wei
- `max_fee_per_gas` - Actually in Wei
- `max_priority_fee_per_gas` - Actually in Wei
- `base_fee_per_gas` - Actually in Wei (blocks)
- `max_fee_per_blob_gas` - Actually in Wei
- `blob_gas_price` - Actually in Wei

**Value Fields:**
- `value` - In native token units (e.g., ETH, KLAY), not Wei
- `tx_fee` - In native token units
- `tx_fee_precise` - In Wei (as string), not native units

**Note:** While descriptions exist in `schema.yml` files, explicit naming would prevent confusion and reduce cognitive load.

---

## Proposed Changes

### 1. Gas Price Fields (Add `_wei` Suffix)

Rename all gas price fields to include `_wei` suffix to explicitly indicate they are in Wei (1e18):

| Current Name | Proposed Name | Location |
|--------------|---------------|----------|
| `gas_price` | `gas_price_wei` | Transactions (Bronze → Gold) |
| `effective_gas_price` | `effective_gas_price_wei` | Transactions (Bronze → Gold) |
| `max_fee_per_gas` | `max_fee_per_gas_wei` | Transactions (Bronze → Gold) |
| `max_priority_fee_per_gas` | `max_priority_fee_per_gas_wei` | Transactions (Bronze → Gold) |
| `base_fee_per_gas` | `base_fee_per_gas_wei` | Blocks (Bronze → Gold) |
| `max_fee_per_blob_gas` | `max_fee_per_blob_gas_wei` | Transactions (Bronze → Gold) |
| `blob_gas_price` | `blob_gas_price_wei` | Transactions (Bronze → Gold) |

### 2. Value Fields (Add `_native` Suffix)

Rename value fields to include `_native` suffix to explicitly indicate they are in native token units:

| Current Name | Proposed Name | Location |
|--------------|---------------|----------|
| `value` | `value_native` | Transactions, Traces (Bronze → Gold) |
| `tx_fee` | `tx_fee_native` | Transactions (Bronze → Gold) |

### 3. Fee Precise Field (Add `_wei` Suffix)

Rename `tx_fee_precise` to clarify it's in Wei (as string):

| Current Name | Proposed Name | Location |
|--------------|---------------|----------|
| `tx_fee_precise` | `tx_fee_precise_wei` | Transactions (Bronze → Gold) |

### 4. Fields That Remain Unchanged

These fields already have clear naming or don't need unit suffixes:
- `gas_used`, `gas_limit`, `cumulative_gas_used` - Gas units (not Wei), naming is clear
- `value_precise_raw` - Already clear: Wei as string
- `value_precise` - Already clear: Native token units as string

---

## Impact Analysis

### Files Requiring Updates

#### Bronze Layer Models
- `nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_blocks.sql`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_transactions.sql`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_genesis_transactions.sql`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_traces.sql`
- `nextgen_dbt/models/chains/evm/kaia/dune/bronze/bronze_kaia_blocks.sql`
- `nextgen_dbt/models/chains/evm/kaia/dune/bronze/bronze_kaia_transactions.sql`
- `nextgen_dbt/models/chains/evm/kaia/dune/bronze/bronze_kaia_traces.sql`

#### Silver Layer Models
- `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/silver_ethereum_blocks.sql`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/silver_ethereum_transactions.sql`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/silver_ethereum_traces.sql`
- `nextgen_dbt/models/chains/evm/kaia/dune/silver/silver_kaia_blocks.sql`
- `nextgen_dbt/models/chains/evm/kaia/dune/silver/silver_kaia_transactions.sql`
- `nextgen_dbt/models/chains/evm/kaia/dune/silver/silver_kaia_traces.sql`

#### Gold Layer Models
- `nextgen_dbt/models/chains/evm/ethereum/flipside/gold/gold_ethereum_blocks.sql`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/gold/gold_ethereum_transactions.sql`
- `nextgen_dbt/models/chains/evm/ethereum/flipside/gold/gold_ethereum_traces.sql`
- `nextgen_dbt/models/chains/evm/kaia/dune/gold/gold_kaia_blocks.sql`
- `nextgen_dbt/models/chains/evm/kaia/dune/gold/gold_kaia_transactions.sql`
- `nextgen_dbt/models/chains/evm/kaia/dune/gold/gold_kaia_traces.sql`

#### Unified EVM Models
- `nextgen_dbt/models/chains/evm/all/fact_evm_blocks.sql`
- `nextgen_dbt/models/chains/evm/all/fact_evm_transactions.sql`
- `nextgen_dbt/models/chains/evm/all/fact_evm_traces.sql`

#### Schema Documentation
- All `schema.yml` files in Bronze, Silver, and Gold layers for both Ethereum and Kaia
- Update column descriptions to reflect new names

#### Downstream Models (Future)
- Any models in `nextgen_dbt/models/core/` that reference these fields
- Any models in `nextgen_dbt/models/chains/evm/` that reference these fields
- Legacy models that may reference these fields (if any)

### Breaking Changes

**⚠️ This is a breaking change** that will affect:
1. Any downstream queries or models that reference the old column names
2. BI tools, dashboards, or reports that query these tables
3. Documentation or notebooks that reference these columns
4. Any external systems that query these tables via SQL

**Mitigation Strategy:**
- Coordinate with data consumers before implementation
- Provide migration guide with old → new name mappings
- Consider deprecation period if needed (though unlikely given internal project)

---

## Implementation Plan

### Phase 1: Preparation
1. **Audit Current Usage**
   - Search codebase for all references to fields being renamed
   - Identify downstream models, queries, or external dependencies
   - Document all affected systems

2. **Communication**
   - Notify data consumers of upcoming changes
   - Share migration timeline and new column names
   - Update any external documentation

### Phase 2: Bronze Layer Updates
1. **Update Bronze SQL Models**
   - Rename columns in SELECT statements
   - Update any calculations that reference these fields
   - Update row hash computations (if they include these fields)

2. **Update Bronze Schema Files**
   - Update `schema.yml` files with new column names
   - Update descriptions to reflect new naming
   - Ensure data types remain consistent

3. **Test Bronze Layer**
   - Run full refresh on Bronze models
   - Validate data correctness
   - Verify incremental logic still works

### Phase 3: Silver Layer Updates
1. **Update Silver SQL Models**
   - Update SELECT statements to use new column names from Bronze
   - Update any calculations (e.g., `block_burn = gas_used * base_fee_per_gas_wei`)
   - Update row hash computations

2. **Update Silver Schema Files**
   - Update `schema.yml` files
   - Update tests if they reference column names

3. **Test Silver Layer**
   - Run full refresh on Silver models
   - Validate data correctness
   - Verify incremental logic still works

### Phase 4: Gold Layer Updates
1. **Update Gold SQL Models**
   - Update SELECT statements to use new column names from Silver
   - Gold is views, so changes propagate automatically

2. **Update Gold Schema Files**
   - Update `schema.yml` files
   - Note that tests are on Silver layer

3. **Test Gold Layer**
   - Verify views compile correctly
   - Validate data correctness

### Phase 5: Unified EVM Layer Updates
1. **Update Unified Models**
   - Update `fact_evm_blocks.sql` to use `base_fee_per_gas_wei`
   - Update `fact_evm_transactions.sql` to use all renamed fields
   - Update `fact_evm_traces.sql` to use `value_native`
   - Update any computed columns that reference these fields

2. **Test Unified Layer**
   - Run full refresh on unified models
   - Validate cross-chain data consistency
   - Verify incremental logic still works

### Phase 6: Downstream Updates
1. **Update Core Models**
   - Search for any references to old column names
   - Update to use new column names
   - Test thoroughly

2. **Update Documentation**
   - Update migration guides
   - Update schema documentation
   - Update any example queries

### Phase 7: Validation
1. **End-to-End Testing**
   - Run full pipeline with test mode
   - Validate data correctness across all layers
   - Compare row counts and sample data

2. **Performance Testing**
   - Verify no performance regressions
   - Check query execution times
   - Validate clustering still works

---

## Example Changes

### Before (Bronze Transactions)
```sql
select
    gas_price * 1e9 as gas_price,  -- Convert Gwei to Wei
    effective_gas_price * 1e9 as effective_gas_price,
    max_fee_per_gas * 1e9 as max_fee_per_gas,
    value,
    tx_fee,
    tx_fee_precise
from ...
```

### After (Bronze Transactions)
```sql
select
    gas_price * 1e9 as gas_price_wei,  -- Convert Gwei to Wei
    effective_gas_price * 1e9 as effective_gas_price_wei,
    max_fee_per_gas * 1e9 as max_fee_per_gas_wei,
    value as value_native,  -- In native token units
    tx_fee as tx_fee_native,  -- In native token units
    tx_fee_precise as tx_fee_precise_wei  -- In Wei (as string)
from ...
```

### Before (Silver Blocks - block_burn calculation)
```sql
select
    gas_used * base_fee_per_gas as block_burn,
    ...
from ...
```

### After (Silver Blocks - block_burn calculation)
```sql
select
    gas_used * base_fee_per_gas_wei as block_burn,
    ...
from ...
```

---

## Testing Checklist

- [ ] Bronze layer models compile and run successfully
- [ ] Silver layer models compile and run successfully
- [ ] Gold layer views compile successfully
- [ ] Unified EVM models compile and run successfully
- [ ] All schema.yml files updated and validated
- [ ] Row counts match between old and new implementations
- [ ] Sample data validation (spot check key records)
- [ ] Incremental logic still works correctly
- [ ] Hash-based incremental filtering still works
- [ ] Cross-chain UNION ALL operations work correctly
- [ ] No downstream models broken
- [ ] Performance benchmarks show no regression
- [ ] Documentation updated

---

## Rollback Plan

If issues are discovered:
1. Revert all changes in single commit
2. Restore previous column names
3. Document issues encountered
4. Re-plan implementation with fixes

---

## Benefits

1. **Immediate Clarity**: Developers can instantly understand units without reading descriptions
2. **Reduced Errors**: Less likely to accidentally use wrong units in calculations
3. **Better Onboarding**: New team members can understand data structure faster
4. **Self-Documenting Code**: Column names themselves document the units
5. **Consistency**: All gas prices explicitly marked as Wei, all values explicitly marked as native

---

## Risks

1. **Breaking Changes**: Any downstream systems will need updates
2. **Migration Effort**: Significant number of files to update
3. **Testing Overhead**: Need thorough testing across all layers
4. **Coordination**: Need to coordinate with data consumers

---

## Timeline Estimate

- **Preparation & Audit**: 1-2 days
- **Bronze Layer Updates**: 1 day
- **Silver Layer Updates**: 1 day
- **Gold Layer Updates**: 0.5 days
- **Unified Layer Updates**: 1 day
- **Downstream Updates**: 1-2 days (depends on usage)
- **Testing & Validation**: 2-3 days
- **Total**: ~8-10 days

---

## Related Documentation

- `nextgen_dbt/documentation/agents/DUNE_CHAIN_MIGRATION_GUIDE.md` - Migration patterns
- `nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/schema.yml` - Current schema definitions
- `nextgen_dbt/models/chains/evm/kaia/dune/bronze/schema.yml` - Current schema definitions

---

## Decision Log

**Date:** 2025-01-XX  
**Decision:** Proceed with renaming gas price fields to include `_wei` suffix and value fields to include `_native` suffix  
**Rationale:** Improves code clarity and reduces potential errors from unit confusion  
**Status:** Planned for future PR

---

## Notes

- This change should be done in a single PR to ensure atomicity
- Consider creating a migration script to help update downstream queries
- May want to add a comment in code explaining the naming convention for future reference
- Consider adding a linting rule to enforce unit suffixes for new gas/value fields

