---
name: validate-native-transfers-for-chain
description: Use when validating fact_evm_native_transfers output for a chain — checks row count and freshness, source distribution (trace vs tx_value vs gas_fee), pricing coverage, amount_usd sanity, ethereum genesis, P2P classification, EOA coverage, and legacy comparison.
---

# Validate Native Transfers for Chain

Validates `fact_evm_native_transfers` output for a specific chain after onboarding or full refresh. Covers both the base table and the P2P labeled layer in one pass.

**Prerequisites:**
- Chain must have data in `GOLD.EVM.NATIVE_TRANSFERS` (run `/materialize-native-transfers-for-chain` first)
- For P2P checks: `eoa_addresses` must include the chain

**Argument:** `$ARGUMENTS` (chain name, e.g., `ethereum`, `polygon`)

---

## Setup

```bash
cd ~/dbt/nextgen_dbt
```

**SQL execution:** Use `snow sql -c artemis` for all queries.

**Table locations:**
- Base table: `CORE.EVM.NATIVE_TRANSFERS` (alias `GOLD.EVM.NATIVE_TRANSFERS`)
- Labeled view: `GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED`
- P2P metrics view: `CORE.METRICS.P2P_TRANSFER_METRICS`
- EOA addresses: `GOLD.EVM.EOA_ADDRESSES`
- Chain metadata: `GOLD.CHAINS_METADATA.GOLD_CHAINS_METADATA`
- Legacy tables (where present): `PC_DBT_DB.PROD.FACT_<CHAIN>_P2P_NATIVE_TRANSFERS`

Read `nextgen_dbt/macros/config/evm_chains_config.sql` and note whether `'traces'` is in `enabled_facts` for this chain — this determines the expected `native_transfer_source` distribution.

---

## Phase 1: Base — Row Count and Freshness

### 1.1: Row count and date span

```sql
SELECT COUNT(*) AS n,
       MIN(block_date) AS min_d,
       MAX(block_date) AS max_d,
       DATEDIFF(day, MIN(block_date), MAX(block_date)) AS span_days,
       COUNT(DISTINCT block_date) AS active_days
FROM CORE.EVM.NATIVE_TRANSFERS
WHERE chain = '{chain}'
LIMIT 1;
```

**Expected:**
- `n` > 0
- `max_d` ≈ CURRENT_DATE - 1 (model excludes today due to incomplete pricing)
- `active_days` ≈ `span_days` (few gaps)

### 1.2: Freshness vs upstream

```sql
SELECT
  (SELECT MAX(block_date) FROM GOLD.EVM.FACT_TRANSACTIONS WHERE chain = '{chain}') AS tx_max,
  (SELECT MAX(block_date) FROM CORE.EVM.NATIVE_TRANSFERS   WHERE chain = '{chain}') AS nt_max,
  DATEDIFF(day,
    (SELECT MAX(block_date) FROM CORE.EVM.NATIVE_TRANSFERS   WHERE chain = '{chain}'),
    (SELECT MAX(block_date) FROM GOLD.EVM.FACT_TRANSACTIONS WHERE chain = '{chain}')
  ) AS lag_days;
```

**Expected:** `lag_days` = 0 or 1 (the +1 is the "exclude today" filter).

---

## Phase 2: Base — Source Distribution

### 2.1: Native transfer source breakdown

```sql
SELECT native_transfer_source,
       COUNT(*) AS cnt,
       MIN(block_date) AS min_d,
       MAX(block_date) AS max_d,
       ROUND(SUM(amount_usd), 2) AS total_usd
FROM CORE.EVM.NATIVE_TRANSFERS
WHERE chain = '{chain}'
GROUP BY 1
ORDER BY cnt DESC;
```

**Expected — exactly TWO source types:**

| Chain type | Expected sources |
|------------|------------------|
| Trace-enabled (`'traces'` in enabled_facts) | `trace` + `gas_fee` |
| Non-trace | `tx_value` + `gas_fee` |

If you see all three (trace + tx_value + gas_fee), the capability gate is broken — re-check `evm_chains_config()` and the `trace_enabled_chain_names` loop in the model.

If you see only `gas_fee` and no value transfers: upstream value column may be null / zero-filtered too aggressively. Investigate.

---

## Phase 3: Base — Amount and Pricing

### 3.1: amount_usd sanity

```sql
SELECT MIN(amount_usd) AS min_u,
       APPROX_PERCENTILE(amount_usd, 0.01) AS p01,
       APPROX_PERCENTILE(amount_usd, 0.50) AS median,
       APPROX_PERCENTILE(amount_usd, 0.99) AS p99,
       MAX(amount_usd) AS max_u,
       AVG(amount_usd) AS avg_u
FROM CORE.EVM.NATIVE_TRANSFERS
WHERE chain = '{chain}' AND amount_usd > 0;
```

**Expected:**
- `median` in the $0.01–$100 range for real activity (gas fees + small transfers)
- `max_u` reasonable (a few billion for big whale txs; not 10^18+)
- **Red flag:** if max or median > 10^12, `amount_usd` was calculated from `amount_raw` instead of `amount_native` — the 10^18 inflation bug. Model should be using `amount_native * price`.

### 3.2: Pricing coverage

```sql
SELECT
    COUNT(*) AS total,
    SUM(CASE WHEN price_usd > 0 THEN 1 ELSE 0 END) AS priced,
    SUM(CASE WHEN price_usd = 0 THEN 1 ELSE 0 END) AS unpriced,
    ROUND(100.0 * SUM(CASE WHEN price_usd > 0 THEN 1 ELSE 0 END) / COUNT(*), 2) AS priced_pct
FROM CORE.EVM.NATIVE_TRANSFERS
WHERE chain = '{chain}';
```

**Expected:** `priced_pct` > 95% for chains with full pricing coverage. Early-history rows may be unpriced; flag the date range:

```sql
SELECT MIN(block_date) AS earliest_unpriced, MAX(block_date) AS latest_unpriced
FROM CORE.EVM.NATIVE_TRANSFERS
WHERE chain = '{chain}' AND price_usd = 0;
```

---

## Phase 4: Base — Ethereum Genesis (ETH only — skip for other chains)

```sql
SELECT COUNT(*) AS n,
       SUM(amount_native) AS total_eth,
       ROUND(SUM(amount_usd), 2) AS total_usd,
       MIN(price_usd) AS min_p,
       MAX(price_usd) AS max_p
FROM CORE.EVM.NATIVE_TRANSFERS
WHERE chain = 'ethereum'
  AND block_number = 0
  AND block_date = '2015-07-29';
```

**Expected:** n ≈ 8,891; total_eth ≈ 72,009,990; price_usd = 0.31 (from `coingecko_price_overrides_seed`).

For all other chains, just confirm there's nothing at block 0 (unless the chain has a meaningful genesis pipeline, which is currently only ethereum).

---

## Phase 5: P2P — Classification Distribution

```sql
SELECT
    labeled_transfer_type,
    native_transfer_source,
    COUNT(*) AS cnt,
    ROUND(SUM(amount_usd), 2) AS total_usd
FROM GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED
WHERE chain = '{chain}'
    AND block_date >= CURRENT_DATE - 7
GROUP BY 1, 2
ORDER BY cnt DESC
LIMIT 30;
```

**Expected:** A mix of categories (p2p, cex_deposit, defi_deposit, etc.). If everything is `p2p` or `uncategorized`, the label joins may be failing — check that `gold_address_labels` and `eoa_addresses` cover the chain.

---

## Phase 6: P2P — EOA Coverage

```sql
SELECT
    COUNT(*) AS total_transfers,
    SUM(CASE WHEN is_from_wallet THEN 1 ELSE 0 END) AS from_eoa_count,
    ROUND(100.0 * SUM(CASE WHEN is_from_wallet THEN 1 ELSE 0 END) / COUNT(*), 2) AS from_eoa_pct,
    SUM(CASE WHEN is_to_wallet THEN 1 ELSE 0 END) AS to_eoa_count,
    ROUND(100.0 * SUM(CASE WHEN is_to_wallet THEN 1 ELSE 0 END) / COUNT(*), 2) AS to_eoa_pct
FROM GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED
WHERE chain = '{chain}'
    AND block_date >= CURRENT_DATE - 7;
```

**Expected:** `from_eoa_pct` > 90% (native senders are almost always EOAs). `to_eoa_pct` lower because recipients include contracts.

If `from_eoa_pct` is near 0%, `eoa_addresses` doesn't yet include the chain — add it before proceeding.

---

## Phase 7: P2P — Gas Fee Exclusion

Gas fees should NOT count toward P2P volume. Verify the metrics view excludes them:

```sql
SELECT COUNT(*) AS gas_fee_p2p_count,
       ROUND(SUM(amount_usd), 2) AS gas_fee_p2p_usd
FROM GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED
WHERE chain = '{chain}'
    AND native_transfer_source = 'gas_fee'
    AND labeled_transfer_type = 'p2p'
    AND block_date >= CURRENT_DATE - 7;
```

The count itself may be non-zero (gas fees going to unlabeled validator/miner EOAs get classified p2p) — that's expected. What matters is that `CORE.METRICS.P2P_TRANSFER_METRICS` filters them out (see Phase 9).

---

## Phase 8: Legacy Comparison

Applicable only for chains with legacy P2P models: `ethereum`, `polygon`, `base`, `optimism`, `arbitrum`, `avalanche`, `tron`, `solana`, `near`. Skip otherwise.

```sql
WITH nextgen AS (
    SELECT block_date,
           SUM(amount_usd) AS nextgen_volume,
           COUNT(*) AS nextgen_count
    FROM GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED
    WHERE chain = '{chain}'
      AND labeled_transfer_type = 'p2p'
      AND native_transfer_source != 'gas_fee'
      AND block_date >= CURRENT_DATE - 30
      AND block_date < CURRENT_DATE
    GROUP BY 1
),
legacy AS (
    SELECT block_timestamp::date AS block_date,
           SUM(amount_usd) AS legacy_volume,
           COUNT(*) AS legacy_count
    FROM PC_DBT_DB.PROD.FACT_{CHAIN_UPPER}_P2P_NATIVE_TRANSFERS
    WHERE block_timestamp >= CURRENT_DATE - 30
      AND block_timestamp < CURRENT_DATE
    GROUP BY 1
)
SELECT COALESCE(n.block_date, l.block_date) AS block_date,
       n.nextgen_volume,
       l.legacy_volume,
       ROUND(100.0 * (n.nextgen_volume - l.legacy_volume) / NULLIF(l.legacy_volume, 0), 2) AS volume_diff_pct,
       n.nextgen_count,
       l.legacy_count
FROM nextgen n
FULL OUTER JOIN legacy l ON n.block_date = l.block_date
ORDER BY block_date DESC
LIMIT 30;
```

**Expected:** Volumes in the same order of magnitude. Nextgen may be higher because it includes tx-value transfers on trace-enabled chains' precursors (legacy only uses trace data from Flipside). Some divergence from different EOA resolution is expected.

---

## Phase 9: P2P Metrics View

```sql
SELECT block_date,
       chain,
       p2p_native_transfer_volume,
       p2p_token_transfer_volume,
       p2p_transfer_volume,
       p2p_transfer_count
FROM CORE.METRICS.P2P_TRANSFER_METRICS
WHERE chain = '{chain}'
  AND block_date >= CURRENT_DATE - 7
ORDER BY block_date DESC
LIMIT 10;
```

**Expected:** Non-zero values for both native and token P2P volumes. `p2p_transfer_volume` = native + token (no double-counting).

---

## Validation Report

Write to `nextgen_dbt/documentation/native_transfers_rollout/{chain}_validation.md`.

```markdown
# Native Transfers Validation: {chain}
Date: YYYY-MM-DD
Operator: Claude Code

## Phase 1: Row Count & Freshness
- Row count: {n}
- Date range: {min_d} to {max_d}
- Lag vs fact_evm_transactions: {lag_days} days

## Phase 2: Source Distribution
- Expected: trace+gas_fee / tx_value+gas_fee (based on enabled_facts)
- Observed: {list with counts}
- [ ] Only two source types present
- [ ] Matches expected capability gate

## Phase 3: Amount & Pricing
- amount_usd median: ${median}
- amount_usd p99: ${p99}
- Priced %: {priced_pct}%
- [ ] No 10^18 inflation
- [ ] Pricing coverage acceptable

## Phase 4: Genesis (ETH only)
- Rows: {n} (expected ~8,891)
- Total ETH: {total_eth} (expected ~72,009,990)
- Price: ${min_p}–${max_p} (expected 0.31)
- [ ] PASS / N/A

## Phase 5: P2P Classification
- labeled_transfer_type distribution: [list]
- [ ] Multiple categories present

## Phase 6: EOA Coverage
- from_eoa_pct: {value}% (expected >90%)
- to_eoa_pct: {value}%

## Phase 7: Gas Fee Exclusion
- gas_fee rows classified p2p: {count} (info only)

## Phase 8: Legacy Comparison
- Volume diff: {pct}% (or N/A if no legacy model)
- Divergence explained: {reason}

## Phase 9: P2P Metrics View
- [ ] Rows returned for chain
- [ ] p2p_transfer_volume = native + token

## Result: PASS / FAIL
```
