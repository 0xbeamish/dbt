---
name: materialize-token-transfers-for-chain
description: Use when running fact_evm_token_transfers for a specific chain — checks prerequisites (decoded events exist with token_transfer classifications), runs the model with only_run_chains, reports transfer results.
---

# Materialize Token Transfers for Chain

Run `fact_evm_token_transfers` for a specific chain after decoded events have been materialized.

## Arguments

- `chain` (required): Chain name

## Workflow

### Step 1: Check prerequisites

**Chain has decoded events:**
```sql
SELECT COUNT(*) as decoded_count, MIN(block_date) as earliest, MAX(block_date) as latest
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>'
LIMIT 1;
```

If 0 rows: STOP. Run `/materialize-decoded-events-for-chain` first.

**Dim has token_transfer classifications for this chain's events:**
```sql
SELECT COUNT(*) as token_transfer_events
FROM GOLD.EVM.DECODED_EVENTS de
INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
    ON de.topic_0 = ed.topic_zero
    AND de.indexed_topic_count = ed.indexed_topic_count
    AND ed.is_current = TRUE
    AND ed.event_category = 'token_transfer'
WHERE de.chain = '<chain>'
LIMIT 1;
```

Report count. If 0, warn that no token transfers will be extracted.

### Step 2: Check current token transfers count

```sql
SELECT COUNT(*) as current_transfers
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>'
LIMIT 1;
```

If already > 0, inform user. Ask whether to proceed or skip.

### Step 3: Run token transfers

```bash
cd ~/dbt/nextgen_dbt && source syncenv && dbt run -s fact_evm_token_transfers --vars '{"only_run_chains": ["<chain>"]}'
```

**NEVER use `--target prod`.**

### Step 4: Verify

```sql
SELECT COUNT(*) as transfer_rows
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>'
LIMIT 1;
```

**Transfer category breakdown:**
```sql
SELECT transfer_category, COUNT(*) as cnt
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>'
GROUP BY 1
ORDER BY cnt DESC
LIMIT 20;
```

### Step 5: Report

```
## Token Transfers Materialization: <chain>

Prerequisites:
- Decoded events: <N> rows (<earliest> to <latest>)
- Token transfer events in dim: <N>

Results:
- Token transfer rows: <N> (was <previous_count>)
- Time elapsed: <duration>

Category breakdown:
| Category        | Count     |
|-----------------|-----------|
| erc20_transfer  | 1,234,567 |
| native_transfer | 456,789   |

Recommended next step: /validate-token-transfers-for-chain <chain>
```

## Key Rules

- Always use `/dbt` skill for dbt commands
- Always use `/snowflake-query` skill for SQL queries
- **NEVER** run with `--target prod`
- Token transfers processes all chains by default — use `only_run_chains` to scope
- Reference: `nextgen_dbt/models/core/evm/CLAUDE.md` for token transfers architecture
