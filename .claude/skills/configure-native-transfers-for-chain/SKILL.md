---
name: configure-native-transfers-for-chain
description: Use when enabling a chain for native_transfers — validates prerequisites (fact_evm_transactions data exists, chain in evm_chains_config), determines trace-enabled vs tx_value source path, and expands the native_transfers_enabled_chains() gate macro in evm_chains_config.sql.
---

# Configure Native Transfers for Chain

Add a chain to the `native_transfers_enabled_chains()` gate macro after validating prerequisites. Run `/materialize-native-transfers-for-chain` afterward to build.

**Snowflake connection:** Use `snow sql -c artemis` for queries.

---

## Phase 1: Preflight

### 1a. Read current gate

Read `nextgen_dbt/macros/config/evm_chains_config.sql` and find the `native_transfers_enabled_chains()` macro. List currently enabled chains.

### 1b. Verify chain is in evm_chains_config with transactions enabled

`fact_evm_native_transfers` reads from `fact_evm_transactions` (always) and optionally `fact_evm_traces`. The chain must be enabled in unified `fact_evm_*` tables first.

```bash
grep -A 3 "name: '{chain}'" nextgen_dbt/macros/config/evm_chains_config.sql
```

Confirm `'transactions'` is in `enabled_facts`. If not, stop — run `/configure-chain-for-combined-evm` first.

Note whether `'traces'` is in `enabled_facts`:
- **Trace-enabled:** chain contributes via `native_transfers_from_traces` + `gas_fees`. No `tx_value` rows.
- **Non-trace:** chain contributes via `native_transfers_from_transactions` (tx_value) + `gas_fees`. No `trace` rows.

This determines what the validate skill expects for `native_transfer_source` distribution.

### 1c. Verify upstream data exists

```sql
-- Transactions (universal requirement)
SELECT COUNT(*) AS n, MIN(block_date) AS earliest, MAX(block_date) AS latest
FROM GOLD.EVM.FACT_TRANSACTIONS
WHERE chain = '{chain}' LIMIT 1;
```

If 0 rows: STOP. Run `/materialize-combined-evm-for-chain` first.

If the chain is trace-enabled, also verify traces:

```sql
SELECT COUNT(*) AS n, MIN(block_date) AS earliest, MAX(block_date) AS latest
FROM GOLD.EVM.FACT_TRACES
WHERE chain = '{chain}' LIMIT 1;
```

If 0 rows and chain is supposed to be trace-enabled: investigate before continuing.

### 1d. Verify pricing dimension has coverage

```sql
-- Pricing for this chain's gas token
SELECT p.coingecko_id,
       COUNT(*) AS price_days,
       MIN(p.date) AS earliest_price,
       MAX(p.date) AS latest_price
FROM GOLD.COINGECKO_TOKEN_PRICES.DAILY_TOKEN_PRICES_BY_ID p
INNER JOIN GOLD.CHAINS_METADATA.GOLD_CHAINS_METADATA c
    ON p.coingecko_id = c.gas_token_coingecko_id
WHERE c.chain = '{chain}' AND c.is_current = TRUE
GROUP BY 1;
```

Flag if `earliest_price` is later than the chain's earliest `block_date` — gap rows will have `price_usd = 0` and `amount_usd = 0`. This may be expected (e.g., CoinGecko coverage starts after chain launch) but should be noted.

### 1e. Estimate run size

Use row counts from Phase 1c to estimate materialization time. Reference points from prior runs:
- ethereum: ~6B rows, ~9m40s on NEXTGEN_EVM_2XL
- chain with ~1B rows: ~2-3 min on 2XL
- small chains (<100M): <1 min on MEDIUM

### 1f. Check if already enabled

If chain is already in the gate, inform the user and ask if they want to re-run (incremental) or skip to validation.

### 1g. Display preflight report

```
=== Preflight: {chain} ===
Chain in evm_chains_config: YES
enabled_facts: [blocks, events, transactions, traces?]
Source path: trace+gas_fee / tx_value+gas_fee
Transactions: {N} rows ({earliest} to {latest})
Traces: {N} rows (only if trace-enabled)
Pricing coverage: {earliest_price} to {latest_price} ({N} days)
Pricing gap: {N} days with no price (if any)
Currently enabled chains: {list}
Status: Ready to enable / Already enabled / Missing prerequisites
```

Wait for user confirmation before proceeding.

---

## Phase 2: Expand Gate

Edit `nextgen_dbt/macros/config/evm_chains_config.sql`:

Find the `native_transfers_enabled_chains()` macro and add the chain to the return list. Maintain alphabetical order within the list.

```jinja
{# Before: #}
{% macro native_transfers_enabled_chains() %}
  {{ return(['ethereum']) }}
{% endmacro %}

{# After (adding arbitrum): #}
{% macro native_transfers_enabled_chains() %}
  {{ return(['arbitrum', 'ethereum']) }}
{% endmacro %}
```

Show git diff to the user for confirmation.

---

## Summary

```
Config updated: {chain} added to native_transfers_enabled_chains()
Source path: trace+gas_fee / tx_value+gas_fee
Next step: /materialize-native-transfers-for-chain {chain}
```

## Key Files

| File | Action |
|------|--------|
| `nextgen_dbt/macros/config/evm_chains_config.sql` | Add chain to `native_transfers_enabled_chains()` |
