# Chain-Aware Incrementals: Scenario Comparison

Quick reference comparing behavior across different scenarios.

## Source CTE Predicates (What We Read)

| Chain | Normal Incremental | New Chain Added (Base) | Forced Chain (Ethereum) |
|-------|-------------------|------------------------|------------------------|
| **Ethereum** | `where block_date >= -4d` | `where block_date >= -4d` | `where 1=1` (FORCED) |
| **Kaia** | `where block_date >= -4d` | `where block_date >= -4d` | `where block_date >= -4d` |
| **Abstract** | `where block_date >= -4d` | `where block_date >= -4d` | `where block_date >= -4d` |
| **Base** | (not configured) | `where 1=1` (NEW) | (not configured) |

## Target MERGE Predicates (What We Scan)

| Scenario | Predicate | Why |
|----------|-----------|-----|
| **Normal Incremental** | `block_date >= -4d` | All chains incremental, scan recent data only |
| **New Chain (Base)** | `block_date >= -4d` | Base has 0 rows in target, no special handling needed |
| **Forced Chain (Ethereum)** | `block_date >= -4d OR chain_id IN ('eth')` | Ethereum has 50M rows in target, must scan all for UPDATEs |

## Performance Metrics

| Scenario | Source Scanned | Target Scanned | Scan Reduction | Notes |
|----------|---------------|----------------|----------------|-------|
| **Normal Incremental** | 200K rows | 200K rows | 99.75% | Optimal for steady state |
| **New Chain** | 5.2M rows | 200K rows | 99.75% | Base: 5M INSERTs, others: incremental |
| **Forced Chain** | 50.2M rows | 50.2M rows | 38% | Ethereum: 50M INSERT/UPDATE, others: incremental |
| **Full Refresh** | 80.5M rows | 80.5M rows | 0% | Rarely needed |

## Registry State

| Scenario | Before | After | Impact on Next Run |
|----------|--------|-------|-------------------|
| **Normal Incremental** | eth, kaia, abstract | eth, kaia, abstract | Same (incremental for all) |
| **New Chain Added** | eth, kaia, abstract | eth, kaia, abstract, base | Base now uses incremental |
| **Forced Chain** | eth, kaia, abstract | eth, kaia, abstract | Same (no registry changes) |
| **Cold Start** | (empty) | eth, kaia, abstract | All chains now in registry |

## Operation Types

| Scenario | Ethereum Ops | Base Ops | Other Chain Ops |
|----------|--------------|----------|-----------------|
| **Normal Incremental** | INSERT/UPDATE (recent) | N/A | INSERT/UPDATE (recent) |
| **New Chain Added** | INSERT/UPDATE (recent) | **INSERT only** (5M) | INSERT/UPDATE (recent) |
| **Forced Chain** | **INSERT/UPDATE (all 50M)** | N/A | INSERT/UPDATE (recent) |

## Why New Chains Don't Need Special Predicates

### Scenario: Adding Base Chain

**Target Table State:**
```
GOLD.EVM.fact_blocks:
  ethereum: 50,000,000 rows ✅
  kaia:     30,000,000 rows ✅
  abstract:    500,000 rows ✅
  base:              0 rows ❌ (NEW - doesn't exist yet)
```

**Option 1: Current Approach (No Special Predicate)**
```sql
-- Target predicate
WHERE dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())

-- Result: Filters to 200K recent rows
-- Base impact: 0 base rows included (base doesn't exist in target)
-- Base operations: 5M INSERTs (all new)
-- Performance: Optimal (no unnecessary scanning)
```

**Option 2: Add Base to Predicate (Unnecessary)**
```sql
-- Target predicate
WHERE dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())
   OR dbt_internal_dest.artemis_chain_id IN ('base_id')

-- Result: Filters to 200K recent rows + base rows
-- Base impact: Still 0 base rows included (base doesn't exist in target)
-- Base operations: Still 5M INSERTs (same result)
-- Performance: OR clause may impact clustering, no benefit
```

**Conclusion**: Adding base to predicate provides **zero benefit** because base has **zero rows** in target.

## Why Forced Chains NEED Special Predicates

### Scenario: Force Ethereum Reload

**Target Table State:**
```
GOLD.EVM.fact_blocks:
  ethereum: 50,000,000 rows ✅ (EXISTS - all historical data)
  kaia:     30,000,000 rows ✅
  abstract:    500,000 rows ✅
```

**Option 1: Without OR Clause (WRONG - Creates Duplicates)**
```sql
-- Target predicate
WHERE dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())

-- Result: Filters to 200K recent rows (4 days, all chains)
-- Ethereum in result: 150K recent ethereum rows
-- Source brings: 50M ethereum rows (full historical)
-- ON clause matches: Only recent 150K ethereum rows
-- Historical 49.85M ethereum rows: NO MATCH
-- Problem: Historical rows INSERT instead of UPDATE
-- Result: DUPLICATES! Old records remain, new copies inserted
```

**Option 2: With OR Clause (CORRECT)**
```sql
-- Target predicate
WHERE dbt_internal_dest.block_date >= dateadd(day, -4, sysdate())
   OR dbt_internal_dest.artemis_chain_id IN ('ethereum_id')

-- Result: Filters to 200K recent (all chains) + 50M ethereum (all time)
-- Ethereum in result: 50M ethereum rows (all historical)
-- Source brings: 50M ethereum rows (full historical)
-- ON clause matches: All 50M ethereum rows
-- Result: UPDATEs for all ethereum records (no duplicates)
```

**Conclusion**: Forced chains MUST be in predicate to ensure historical data is **UPDATED**, not **INSERTED** as duplicates.

## Decision Matrix

| Condition | Special Predicate Needed? | Reason |
|-----------|--------------------------|--------|
| Chain in registry + incremental | ❌ No | Date filter sufficient |
| Chain NOT in registry (new) | ❌ No | 0 rows in target, pure INSERTs |
| Chain in registry + forced | ✅ Yes | Must scan all chain rows for UPDATEs |
| Full refresh | ❌ No | No predicates in full refresh |

## Cost Analysis

Approximate Snowflake costs (example warehouse):

| Scenario | Compute Time | Relative Cost | Notes |
|----------|-------------|---------------|-------|
| Normal Incremental | 30 seconds | 1x (baseline) | Optimal for daily runs |
| New Chain Added | 5 minutes | 10x | One-time cost, amortized |
| Forced Chain | 45 minutes | 90x | Only when needed (data quality issues) |
| Full Refresh | 2 hours | 240x | Rarely needed (schema changes) |

**Recommendation**: Use selectors for automated orchestration, minimize forced chain reloads.

---

**Related**: See [README.md](./README.md) for full architecture details.
