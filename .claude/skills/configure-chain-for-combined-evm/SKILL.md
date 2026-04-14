---
name: configure-chain-for-combined-evm
description: Use when enabling a chain in the unified GOLD.EVM.FACT_* tables — validates Gold tables have data, updates enabled_facts in evm_chains_config.sql, shows preflight report and diff.
---

# Configure Chain for Combined EVM

Update `evm_chains_config.sql` to enable a chain's fact types in the unified `GOLD.EVM.FACT_*` tables. This is the config-change step — run `/materialize-combined-evm-for-chain` afterward to build.

## Usage

```
/configure-chain-for-combined-evm <chain> [fact_types...]
/configure-chain-for-combined-evm <chain> --all-facts
```

## Arguments

- `chain` (required): Chain name — must match the `name` field in `evm_chains_config.sql`
- `fact_types` (optional): Space-separated list from: `blocks`, `events`, `traces`, `transactions`. Defaults to `events` only.
- `--all-facts`: Enable all available fact types (only what has Gold models, not necessarily all four).

## Workflow

### Phase 1: Preflight

1. Read `nextgen_dbt/macros/config/evm_chains_config.sql` to find the chain entry.
   - If the chain name does not exist in the config, STOP and tell the user. List available chain names for reference.
   - Note the current `available_facts` (what Gold models exist) and `enabled_facts` (what's active in unified).

2. Determine which fact types to enable:
   - If `--all-facts` was passed, use the chain's `available_facts` list (not all four — only what has Gold models).
   - If specific fact types were passed, validate each is in the chain's `available_facts`. STOP if any are not available — the Gold model doesn't exist.
   - If no fact types were passed, default to `['events']`.
   - Identify which requested types are NEW (not already in the chain's `enabled_facts` list) vs already active.

3. For each requested fact type, use the `/snowflake-query` skill to run these checks:

   **Check Gold table exists and has data:**
   ```sql
   SELECT table_name, row_count
   FROM GOLD.INFORMATION_SCHEMA.TABLES
   WHERE table_schema = '<CHAIN_UPPER>'
     AND table_name = 'FACT_<TYPE_UPPER>'
   LIMIT 10;
   ```
   - If Gold table has 0 rows or does not exist, STOP and warn: "Chain needs Gold build first. Run `/materialize-chain` before enabling in unified tables."

   **Check if chain already exists in unified table:**
   ```sql
   SELECT COUNT(*) as cnt
   FROM GOLD.EVM.FACT_<TYPE>
   WHERE chain = '<chain_lower>'
   LIMIT 1;
   ```

4. Estimate backfill tier based on Gold table row counts:
   - **Small**: < 500M total events across all requested types
   - **Medium**: 500M - 5B
   - **Large**: 5B+

5. Display a preflight report:

   ```
   ## Preflight Report: <chain>

   | Fact Type     | Gold Rows     | Already in Unified? | Status     |
   |---------------|---------------|---------------------|------------|
   | events        | 1,234,567,890 | No                  | NEW        |
   | transactions  | 987,654,321   | No                  | NEW        |
   | blocks        | 45,000,000    | Yes (already there) | SKIP       |

   Estimated tier: Medium (1.2B rows to backfill)
   Config changes needed: Add events+transactions to enabled_facts

   Proceed? (y/n)
   ```

   Wait for user confirmation before continuing.

### Phase 2: Config Change

1. Edit `nextgen_dbt/macros/config/evm_chains_config.sql`:
   - Update the chain's `enabled_facts` list to include the requested types.
   - **MERGE rule**: If the chain already has some fact types in `enabled_facts`, merge new ones into the existing list. Never remove existing active types.
   - Preserve the ordering convention: `['blocks', 'events', 'traces', 'transactions']` (alphabetical).

2. Show the diff to the user for review. Use `git diff` on the file.

### Phase 3: Summary

```
## Config Updated: <chain>

enabled_facts: <old> -> <new>

Next step: /materialize-combined-evm-for-chain <chain>
```

## Key Rules

- Always use the `/snowflake-query` skill for SQL queries. Include LIMIT clauses per CLAUDE.md rules.
- If a Gold table has 0 rows, **STOP** and warn. The chain needs its Gold pipeline built first.
- **NEVER** modify `available_facts` — that reflects structural truth about which Gold models exist.
- The config file is: `nextgen_dbt/macros/config/evm_chains_config.sql`

## Key Files

| File | Action |
|------|--------|
| `nextgen_dbt/macros/config/evm_chains_config.sql` | Read current config, modify `enabled_facts` list |
