---
name: materialize-chain
description: Use when running dbt to materialize a chain's per-chain models (RAW through Gold) in Snowflake — handles execution order, warehouse selection, full-refresh for first runs, and verifies data lands correctly.
---

# Materialize Chain

Run dbt to create per-chain tables and views in Snowflake after model files have been written.

## Arguments

- `chain` (required): Chain name
- `--full-refresh` (optional): Force full refresh (required for first materialization)
- `--test-mode` (optional): Run with `test_mode: true` for smaller dev samples

## Workflow

### Step 1: Discover chain models

```bash
ls nextgen_dbt/models/chains/evm/<chain>/*/raw/*.sql
ls nextgen_dbt/models/chains/evm/<chain>/*/bronze/*.sql
ls nextgen_dbt/models/chains/evm/<chain>/*/gold/*.sql
```

Determine provider directory and which fact types have models (blocks, events, transactions, traces).

### Step 2: Verify prerequisites

Check that all config prerequisites exist:
- Chain in `evm_chains_config.sql`
- Chain in `dbt_project.yml`
- Schema.yml files exist for each layer

If any are missing, STOP and recommend running `/setup-chain-prerequisites` first.

### Step 3: Run dbt

Use the `/dbt` skill. Run from `nextgen_dbt/`:

**First materialization (tables don't exist yet):**
```bash
cd ~/dbt/nextgen_dbt && source syncenv && dbt run --select group:<chain> --full-refresh
```

**Subsequent runs (incremental):**
```bash
cd ~/dbt/nextgen_dbt && source syncenv && dbt run --select group:<chain>
```

**Test mode (small sample):**
```bash
cd ~/dbt/nextgen_dbt && source syncenv && dbt run --select group:<chain> --full-refresh --vars '{"test_mode": true}'
```

**NEVER use `--target prod`.**

### Step 4: Verify data landed

For each Gold model, query Snowflake:

```sql
SELECT table_name, row_count
FROM GOLD.INFORMATION_SCHEMA.TABLES
WHERE table_schema = '<CHAIN_UPPER>'
ORDER BY table_name
LIMIT 10;
```

### Step 5: Update available_facts

After Gold tables are verified, update `evm_chains_config.sql` to reflect which Gold models now exist:

```python
'available_facts': ['blocks', 'events', 'transactions']  # whatever was materialized
```

### Step 6: Report

```
## Materialization Report: <chain>

| Layer   | Model                    | Status  | Rows       | Time    |
|---------|--------------------------|---------|------------|---------|
| RAW     | raw_<chain>_blocks       | SUCCESS | 1,234,567  | 45s     |
| Bronze  | bronze_<chain>_blocks    | SUCCESS | 1,234,567  | 1m 12s  |
| Gold    | gold_<chain>_blocks      | SUCCESS | 1,234,567  | <1s     |

available_facts updated: ['blocks', 'events', 'transactions']
```

## Key Rules

- Always use the `/dbt` skill for dbt commands
- **NEVER** run with `--target prod`
- First materialization MUST use `--full-refresh`
- Gold models are views — they materialize instantly
- Update `available_facts` in config after successful materialization
