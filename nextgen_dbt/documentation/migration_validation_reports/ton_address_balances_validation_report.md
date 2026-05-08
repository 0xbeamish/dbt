# TON Address Balances — Migration Validation Report

## Summary

- **Validation Date:** TBD (run before merging)
- **Validator:** Claude Code (automated) + manual review
- **Scope:** `fact_tvm_address_balances` + `vw_tvm_*` views vs legacy `ton.prod_core.ez_ton_address_balances_by_token` + `dim_ton_current_balances`
- **Linear Ticket:** ART-7552 (parent)

---

## Models in this slice

| Model | Schema | Materialization | Notes |
|---|---|---|---|
| `fact_tvm_token_transfers` | `GOLD.TVM` | **incremental** (was view) | Flipped to incremental delete+insert keyed on (artemis_chain_id, block_date). Read-cost parity with `fact_evm_token_transfers`. |
| `fact_tvm_address_balances` | `GOLD.TVM` | incremental | Daily-grain running cumulative balance per (chain, address, contract). Direct port of `fact_evm_address_balances` template. |
| `vw_tvm_address_balances_enriched` | `GOLD.TVM` | view | Adds `_usd` columns + `is_reserve_for_this_token` dim flag. No decimals JOIN (TVM bronze pre-adjusts). |
| `vw_tvm_address_balances_labeled` | `GOLD.TVM` | view | Adds address labels from legacy `DIM_ALL_ADDRESSES_LABELED_GOLD`. |
| `vw_tvm_current_balances` | `GOLD.TVM` | view | Latest row per (chain, address, contract). Equivalent to legacy `dim_ton_current_balances`. |

---

## Parity contract

> For every `(address, contract, day)`: `nextgen.balance_native` at end-of-day MUST equal `legacy.MAX_BY(balance_token, block_timestamp)` collapsed to that day, modulo two known by-design deltas.

### Known by-design deltas

| Delta source | Direction | Magnitude | Why |
|---|---|---|---|
| Multi-leg jetton routing | nextgen ≠ legacy | ~0.6% of rows | Nextgen bronze preserves multi-leg events via composite PK `(tx_hash, tx_lt, jetton_wallet, to_address)`. Legacy QUALIFY-tx-hash dedup drops these. Nextgen is more correct. |
| FLOAT precision drift | nextgen ≥ legacy | < 1e-3 USD typical | Legacy stores `balance_token::float` (15-17 sig figs). Nextgen NUMBER(38,18) preserves precision. For most addresses identical at 6-decimal display. |

Anything outside these two buckets blocks merge.

---

## Validation queries

Run these from `~/dbt/` after `dbt run -s +fact_tvm_address_balances --target dev`.

### 1. Schema sanity

```sql
SELECT column_name, data_type
FROM PC_DBT_DB.INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'DEV_AKHIL'
  AND table_name = 'ADDRESS_BALANCES'
ORDER BY ordinal_position
LIMIT 30;
```

Expected columns (in order): `artemis_chain_id`, `chain`, `vm_type`, `block_date`, `address`, `contract_address`, `daily_credits_native`, `daily_debits_native`, `daily_net_flow_native`, `transfer_count`, `balance_native`.

### 2. Row count + density

```sql
SELECT
    block_date,
    COUNT(*) as rows,
    COUNT(DISTINCT address) as distinct_addresses,
    COUNT(DISTINCT contract_address) as distinct_contracts
FROM PC_DBT_DB.DEV_AKHIL.ADDRESS_BALANCES
WHERE chain = 'ton'
  AND block_date >= CURRENT_DATE - 7
GROUP BY 1
ORDER BY 1 DESC
LIMIT 7;
```

Expected: ~tens of thousands of rows/day per stablecoin (USDT/USDe/XAUT0). Density should match `dim_ton_current_balances` distinct address counts within ~0.6%.

### 3. End-of-day balance equality (the key parity test)

```sql
WITH legacy_eod AS (
    SELECT
        address,
        contract_address,
        TO_DATE(block_timestamp) AS block_date,
        MAX_BY(balance_token, block_timestamp) AS legacy_balance
    FROM ton.prod_core.ez_ton_address_balances_by_token
    WHERE TO_DATE(block_timestamp) BETWEEN '2026-04-20' AND '2026-04-26'
    GROUP BY 1, 2, 3
),
nextgen_eod AS (
    SELECT
        address,
        contract_address,
        block_date,
        balance_native AS nextgen_balance
    FROM PC_DBT_DB.DEV_AKHIL.ADDRESS_BALANCES
    WHERE chain = 'ton'
      AND block_date BETWEEN '2026-04-20' AND '2026-04-26'
)
SELECT
    CASE
        WHEN l.address IS NULL THEN 'NEXTGEN_ONLY'
        WHEN n.address IS NULL THEN 'LEGACY_ONLY'
        WHEN ABS(n.nextgen_balance - l.legacy_balance) < 1e-9 THEN 'EXACT'
        WHEN ABS(n.nextgen_balance - l.legacy_balance) < 1e-3 THEN 'PRECISION_DRIFT'
        WHEN ABS(n.nextgen_balance - l.legacy_balance) / NULLIF(ABS(l.legacy_balance), 0) < 0.01
            THEN 'WITHIN_1PCT'
        ELSE 'INVESTIGATE'
    END AS bucket,
    COUNT(*) AS row_count,
    SUM(ABS(COALESCE(n.nextgen_balance, 0) - COALESCE(l.legacy_balance, 0))) AS total_abs_delta
FROM legacy_eod l
FULL OUTER JOIN nextgen_eod n
    ON l.address = n.address
   AND l.contract_address = n.contract_address
   AND l.block_date = n.block_date
GROUP BY 1
ORDER BY row_count DESC
LIMIT 10;
```

Expected:
- `EXACT`: 99%+ of rows
- `PRECISION_DRIFT`: small population, all sub-cent
- `NEXTGEN_ONLY` + `WITHIN_1PCT`: ~0.6% (multi-leg routing delta)
- `LEGACY_ONLY` + `INVESTIGATE`: should be empty

### 4. Top-delta drill-down

If `INVESTIGATE` is non-empty, surface the worst offenders:

```sql
WITH legacy_eod AS (...same as above...),
nextgen_eod AS (...same as above...)
SELECT
    COALESCE(l.address, n.address) AS address,
    COALESCE(l.contract_address, n.contract_address) AS contract_address,
    COALESCE(l.block_date, n.block_date) AS block_date,
    l.legacy_balance,
    n.nextgen_balance,
    n.nextgen_balance - l.legacy_balance AS delta
FROM legacy_eod l
FULL OUTER JOIN nextgen_eod n USING (address, contract_address, block_date)
WHERE ABS(COALESCE(n.nextgen_balance, 0) - COALESCE(l.legacy_balance, 0))
      / NULLIF(ABS(l.legacy_balance), 0) >= 0.01
ORDER BY ABS(COALESCE(delta, 0)) DESC
LIMIT 100;
```

Each row should be either: (a) a multi-leg routing recipient nextgen credits but legacy drops, or (b) an address with multiple jetton-wallet contracts the legacy QUALIFY collapsed.

### 5. Daily-flow equality

Cross-check that the unpivot + GROUP BY produced identical credits/debits to summing the legacy splits:

```sql
WITH legacy_credit AS (
    SELECT address, contract_address, TO_DATE(block_timestamp) AS block_date,
           SUM(credit) AS legacy_credit
    FROM ton.prod_core.fact_ton_address_credit_by_token
    WHERE TO_DATE(block_timestamp) BETWEEN '2026-04-20' AND '2026-04-26'
    GROUP BY 1, 2, 3
),
legacy_debit AS (
    SELECT address, contract_address, TO_DATE(block_timestamp) AS block_date,
           SUM(debit) AS legacy_debit
    FROM ton.prod_core.fact_ton_address_debit_by_token
    WHERE TO_DATE(block_timestamp) BETWEEN '2026-04-20' AND '2026-04-26'
    GROUP BY 1, 2, 3
)
SELECT
    nb.block_date,
    COUNT(*) AS row_count,
    SUM(ABS(COALESCE(nb.daily_credits_native, 0) - COALESCE(lc.legacy_credit, 0))) AS credit_abs_delta,
    SUM(ABS(COALESCE(nb.daily_debits_native, 0) - COALESCE(ld.legacy_debit, 0))) AS debit_abs_delta
FROM PC_DBT_DB.DEV_AKHIL.ADDRESS_BALANCES nb
LEFT JOIN legacy_credit lc USING (address, contract_address, block_date)
LEFT JOIN legacy_debit ld USING (address, contract_address, block_date)
WHERE nb.chain = 'ton' AND nb.block_date BETWEEN '2026-04-20' AND '2026-04-26'
GROUP BY 1
ORDER BY 1
LIMIT 7;
```

Expected: per-day deltas dominated by the multi-leg routing rows; aggregate delta should be tiny relative to daily totals.

### 6. Current balances vs legacy `dim_ton_current_balances`

```sql
WITH legacy_current AS (
    SELECT address, contract_address, token_balance AS legacy_balance
    FROM ton.prod_core.dim_ton_current_balances
),
nextgen_current AS (
    SELECT address, contract_address, balance_native AS nextgen_balance
    FROM PC_DBT_DB.DEV_AKHIL.VW_CURRENT_BALANCES
)
SELECT
    CASE
        WHEN l.address IS NULL THEN 'NEXTGEN_ONLY'
        WHEN n.address IS NULL THEN 'LEGACY_ONLY'
        WHEN ABS(n.nextgen_balance - l.legacy_balance) < 1e-9 THEN 'EXACT'
        WHEN ABS(n.nextgen_balance - l.legacy_balance) / NULLIF(ABS(l.legacy_balance), 0) < 0.01
            THEN 'WITHIN_1PCT'
        ELSE 'INVESTIGATE'
    END AS bucket,
    COUNT(*) AS row_count
FROM legacy_current l
FULL OUTER JOIN nextgen_current n USING (address, contract_address)
GROUP BY 1
ORDER BY row_count DESC
LIMIT 10;
```

---

## Run plan (in dev, before merging)

```bash
# 1. Ensure fact_tvm_token_transfers has data (now incremental)
dbt run --project-dir nextgen_dbt -s fact_tvm_token_transfers --target dev \
  --vars '{"only_run_chains": ["ton"], "lookback_days": 30, "test_mode": true}'

# 2. Build address_balances from genesis-of-window (no clone — first run)
dbt run --project-dir nextgen_dbt -s fact_tvm_address_balances --target dev \
  --vars '{"only_run_chains": ["ton"], "lookback_days": 30, "test_mode": true}'

# 3. Build the 3 views (cheap)
dbt run --project-dir nextgen_dbt \
  -s vw_tvm_address_balances_enriched vw_tvm_address_balances_labeled vw_tvm_current_balances \
  --target dev

# 4. Run schema tests
dbt test --project-dir nextgen_dbt -s fact_tvm_address_balances --target dev

# 5. Run validation queries 1-6 above against DEV_AKHIL.
```

---

## Phase results

| Phase | Status | Notes |
|---|---|---|
| 1. fact_tvm_token_transfers materialization flip | TBD | |
| 2. fact_tvm_address_balances first incremental build | TBD | |
| 3. Schema sanity (Q1) | TBD | |
| 4. Row count + density (Q2) | TBD | |
| 5. End-of-day balance equality (Q3) | TBD | EXACT % |
| 6. Top-delta drill-down (Q4) | TBD | All deltas in known buckets |
| 7. Daily-flow equality (Q5) | TBD | |
| 8. Current balances parity (Q6) | TBD | |

---

## Notes for reviewer

- **Macro reuse**: `build_ab_pred_filter` and `build_ab_cte_filter` are reused unchanged from EVM — they're chain-agnostic by design.
- **Bridge case-discipline**: `create_backfill_targets_bridge` gained a `preserve_case` kwarg (default false, no-op for EVM). TVM passes `preserve_case=true` so case-sensitive jetton master / wallet addresses match verbatim. Same gating principle as `bronze_protocol_contracts` (PR #4054 fleet-wide change).
- **Decimals JOIN deliberately omitted**: TVM bronze pre-decimal-adjusts amounts to NUMBER(38,18). The EVM `coingecko_contract_metadata` + `enforced_token_decimals` JOIN is unnecessary here.
- **Address labels still legacy**: `vw_tvm_address_balances_labeled` joins `PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD` (same as EVM and the existing TVM stablecoin labeled view). Swap to `dim_address_labels` when nextgen labels land.
