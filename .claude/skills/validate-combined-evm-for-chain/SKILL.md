---
name: validate-combined-evm-for-chain
description: Use when verifying that a chain's data in unified GOLD.EVM.FACT_* tables matches its per-chain Gold tables — row count comparison, date range check, anomaly detection.
---

# Validate Combined EVM for Chain

Verify that a chain's data in the unified `GOLD.EVM.FACT_*` tables matches its per-chain Gold tables after materialization.

## Arguments

- `chain` (required): Chain name matching `evm_chains_config.sql`

## Workflow

### Step 1: Determine enabled fact types

Read `nextgen_dbt/macros/config/evm_chains_config.sql` and find the chain's `enabled_facts`.

### Step 2: For each enabled fact type, run verification queries

**Row count in unified:**
```sql
SELECT COUNT(*) as rows
FROM GOLD.EVM.FACT_<TYPE>
WHERE chain = '<chain>'
LIMIT 1;
```

**Date range in unified:**
```sql
SELECT MIN(block_date) as earliest, MAX(block_date) as latest
FROM GOLD.EVM.FACT_<TYPE>
WHERE chain = '<chain>'
LIMIT 1;
```

**Gold vs unified comparison:**
```sql
SELECT 'unified' as src, COUNT(*) as rows
FROM GOLD.EVM.FACT_<TYPE>
WHERE chain = '<chain>'
UNION ALL
SELECT 'gold' as src, COUNT(*) as rows
FROM GOLD.<CHAIN_UPPER>.FACT_<TYPE_UPPER>
LIMIT 10;
```

### Step 3: Display verification report

```
## Verification Report: <chain>

| Fact Type     | Gold Rows     | Unified Rows  | Match? | Date Range                    |
|---------------|---------------|---------------|--------|-------------------------------|
| events        | 1,234,567,890 | 1,234,567,890 | YES    | 2021-01-01 to 2026-03-09      |
| transactions  | 987,654,321   | 987,654,321   | YES    | 2021-01-01 to 2026-03-09      |
```

### Step 4: Flag anomalies

Warn the user if any of these occur:
- Row count mismatch > 5% between Gold and Unified
- NULL or missing date range values
- 0 rows in unified after build
- Any enabled fact type missing from unified

## Key Rules

- Always use `/snowflake-query` skill for SQL queries
- Include LIMIT clauses per CLAUDE.md rules
- All queries use full FQN: `GOLD.EVM.FACT_<TYPE>`
