---
name: configure-address-balances-for-chain
description: Use when enabling a chain for address_balances — validates prerequisites (token_transfers data exists), estimates size, expands the address_balances_enabled_chains() gate macro in evm_chains_config.sql.
---

# Configure Address Balances for Chain

Add a chain to the `address_balances_enabled_chains()` gate macro after validating it has token_transfers data. Run `/materialize-address-balances-for-chain` afterward to build.

**Snowflake connection:** Use `snow sql -c dbt --warehouse NEXTGEN_EVM_SMALL` for queries. Use `--warehouse NEXTGEN_EVM_MEDIUM` for chains with > 1B transfers.

---

## Phase 1: Preflight

### 1a. Read current gate

Read `nextgen_dbt/macros/config/evm_chains_config.sql` and find the `address_balances_enabled_chains()` macro. List currently enabled chains.

### 1b. Validate chain exists and has data

```sql
-- Verify chain has data in token_transfers
SELECT COUNT(*) as transfer_count,
       MIN(block_date) as earliest,
       MAX(block_date) as latest,
       COUNT(DISTINCT block_date) as active_dates
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '{chain}'
LIMIT 1;
```

If 0 rows: STOP. Chain needs token_transfers data first. Run `/materialize-token-transfers-for-chain`.

### 1c. Estimate size

```sql
-- Position count and transfer volume
SELECT
    COUNT(*) as transfers,
    APPROX_COUNT_DISTINCT(from_address || '|' || contract_address) as approx_from_positions,
    APPROX_COUNT_DISTINCT(to_address || '|' || contract_address) as approx_to_positions,
    DATEDIFF(day, MIN(block_date), MAX(block_date)) as date_span_days
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '{chain}';
```

### 1d. Check if already enabled

If chain is already in the gate, inform the user and ask if they want to re-run (incremental) or skip to validation.

### 1e. Display preflight report

```
=== Preflight: {chain} ===
Token transfers: {N} rows ({earliest} to {latest}, {days} days)
Estimated positions: ~{N} (from) + ~{N} (to)
Currently enabled chains: {list}
Status: Ready to enable / Already enabled / No data
```

Wait for user confirmation before proceeding.

---

## Phase 2: Expand Gate

Edit `nextgen_dbt/macros/config/evm_chains_config.sql`:

Find the `address_balances_enabled_chains()` macro and add the chain to the return list. Maintain alphabetical order within the list.

```python
# Before:
{% macro address_balances_enabled_chains() %}
  {{ return(['tempo']) }}
{% endmacro %}

# After (adding plasma):
{% macro address_balances_enabled_chains() %}
  {{ return(['plasma', 'tempo']) }}
{% endmacro %}
```

Show git diff to the user for confirmation.

---

## Summary

```
Config updated: {chain} added to address_balances_enabled_chains()
Next step: /materialize-address-balances-for-chain {chain}
```

## Key Files

| File | Action |
|------|--------|
| `nextgen_dbt/macros/config/evm_chains_config.sql` | Add chain to `address_balances_enabled_chains()` |
