---
name: materialize-combined-evm-for-chain
description: Use when running the unified FACT_EVM_* models after enabling a chain in config — builds fact_evm_blocks/events/traces/transactions for newly enabled fact types.
---

# Materialize Combined EVM for Chain

Run the unified `GOLD.EVM.FACT_*` models after a chain has been configured via `/configure-chain-for-combined-evm`.

## Arguments

- `chain` (required): Chain name matching `evm_chains_config.sql`
- `fact_types` (optional): Space-separated list. If omitted, reads from config's `enabled_facts`.

## Workflow

### Step 1: Determine fact types to build

Read `nextgen_dbt/macros/config/evm_chains_config.sql` and find the chain's `enabled_facts`. If fact_types argument was provided, use those instead.

For each fact type, check if the chain already has data in the unified table:

```sql
SELECT COUNT(*) as cnt
FROM GOLD.EVM.FACT_<TYPE>
WHERE chain = '<chain>'
LIMIT 1;
```

Only build fact types where count = 0 (new) or where the user explicitly requests a rebuild.

### Step 2: Build unified models

For each fact type to build, use the `/dbt` skill:

```bash
cd ~/dbt/nextgen_dbt && source syncenv && dbt run -s fact_evm_<type>
```

**NEVER use `--target prod`.** Always run in dev.

If the chain has 5B+ rows across Gold tables, warn:
> "This chain has 5B+ rows. The backfill will be long. Consider running one fact type at a time."

### Step 3: Report

For each built model, report:
- Success/failure
- Time elapsed
- Row count after build

```
## Materialization Report: <chain>

| Fact Type     | Status  | Time    | Rows Added  |
|---------------|---------|---------|-------------|
| events        | SUCCESS | 2m 30s  | 1,234,567   |
| transactions  | SUCCESS | 1m 45s  | 987,654     |

Next step: /validate-combined-evm-for-chain <chain>
```

## Key Rules

- Always use the `/dbt` skill for dbt commands
- **NEVER** run with `--target prod`
- The `build_evm_union_all_sql` macro auto-detects new chains and performs a full backfill
- Unified models: `nextgen_dbt/models/chains/evm/_all/fact_evm_{blocks,events,traces,transactions}.sql`
- The macro that consumes the config: `nextgen_dbt/macros/sql_operations/build_evm_union_all_sql.sql`
