---
name: validate-p2p-native-transfers-for-chain
description: Validate P2P native transfer classification for a chain — checks labeled_transfer_type distribution, gas fee exclusion, EOA coverage, and legacy comparison.
---

# Validate P2P Native Transfers for Chain

Validates the P2P classification layer for native transfers on a specific chain. Run this after the chain has data in `fact_evm_native_transfers` and `eoa_addresses`.

**Prerequisites:**
- Chain must have data in `GOLD.EVM.NATIVE_TRANSFERS`
- `eoa_addresses` must include the chain
- `native_transfer_source` column must exist (requires `--full-refresh` after schema change)

**Argument:** `$ARGUMENTS` (chain name, e.g., `ethereum`, `polygon`)

---

## Setup

```bash
cd ~/dbt/nextgen_dbt
```

**SQL execution:** Use `snowsql -c artemis` for all queries.

**Table locations:**
- Native transfers base: `GOLD.EVM.NATIVE_TRANSFERS` (alias of `CORE.EVM.NATIVE_TRANSFERS`)
- Native transfers labeled view: `GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED`
- Token transfers labeled view: `GOLD.EVM.VW_TOKEN_TRANSFERS_LABELED`
- P2P metrics view: `CORE.METRICS.P2P_TRANSFER_METRICS`
- EOA addresses: `GOLD.EVM.EOA_ADDRESSES`
- Legacy tables: `PC_DBT_DB.PROD.FACT_<CHAIN>_P2P_NATIVE_TRANSFERS`

---

## Phase 1: Labeled Transfer Type Distribution

### Step 1.1: Classification Breakdown

Check the distribution of `labeled_transfer_type` for the chain:

```sql
SELECT
    labeled_transfer_type,
    native_transfer_source,
    COUNT(*) as cnt,
    ROUND(SUM(amount_usd), 2) as total_usd
FROM GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED
WHERE chain = '<chain>'
    AND block_date >= CURRENT_DATE - 7
GROUP BY 1, 2
ORDER BY cnt DESC
LIMIT 30;
```

**Expected:** Should see a mix of categories (p2p, cex_deposit, defi_deposit, etc.). If everything is 'p2p' or 'uncategorized', the label joins may be failing.

### Step 1.2: Gas Fee Exclusion Verification

Verify that gas fees are NOT classified as P2P when they go to miner/validator EOAs:

```sql
SELECT COUNT(*) as gas_fee_p2p_count
FROM GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED
WHERE chain = '<chain>'
    AND native_transfer_source = 'gas_fee'
    AND labeled_transfer_type = 'p2p'
    AND block_date >= CURRENT_DATE - 7;
```

**Note:** This may be non-zero if gas fee recipients are unlabeled EOAs. The number itself isn't wrong — the `vw_p2p_transfer_metrics` view filters `native_transfer_source != 'gas_fee'` to exclude them regardless. This check verifies the column exists and is populated.

### Step 1.3: Native Transfer Source Distribution

```sql
SELECT
    native_transfer_source,
    COUNT(*) as cnt,
    ROUND(SUM(amount_usd), 2) as total_usd
FROM GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED
WHERE chain = '<chain>'
    AND block_date >= CURRENT_DATE - 7
GROUP BY 1
ORDER BY cnt DESC;
```

**Expected:** Three source types: 'trace', 'gas_fee', 'tx_value'. If `native_transfer_source` is NULL for all rows, the base table hasn't been full-refreshed since the column was added.

---

## Phase 2: EOA Coverage

### Step 2.1: EOA Match Rate

Check what percentage of from/to addresses are matched in `eoa_addresses`:

```sql
SELECT
    COUNT(*) as total_transfers,
    SUM(CASE WHEN is_from_wallet THEN 1 ELSE 0 END) as from_eoa_count,
    ROUND(100.0 * SUM(CASE WHEN is_from_wallet THEN 1 ELSE 0 END) / COUNT(*), 2) as from_eoa_pct,
    SUM(CASE WHEN is_to_wallet THEN 1 ELSE 0 END) as to_eoa_count,
    ROUND(100.0 * SUM(CASE WHEN is_to_wallet THEN 1 ELSE 0 END) / COUNT(*), 2) as to_eoa_pct
FROM GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED
WHERE chain = '<chain>'
    AND block_date >= CURRENT_DATE - 7;
```

**Expected:** `from_eoa_pct` should be high (>90%) since native transfer senders are almost always EOAs. `to_eoa_pct` will be lower as recipients include contracts.

---

## Phase 3: Legacy Comparison

Only applicable for chains with legacy P2P models: ethereum, polygon, base, optimism, arbitrum, avalanche, tron, solana, near.

### Step 3.1: Daily P2P Native Volume Comparison

Compare nextgen P2P native volume against legacy (last 30 days):

```sql
WITH nextgen AS (
    SELECT
        block_date,
        SUM(amount_usd) as nextgen_volume,
        COUNT(*) as nextgen_count
    FROM GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED
    WHERE chain = '<chain>'
        AND labeled_transfer_type = 'p2p'
        AND native_transfer_source != 'gas_fee'
        AND block_date >= CURRENT_DATE - 30
        AND block_date < CURRENT_DATE
    GROUP BY 1
),
legacy AS (
    SELECT
        block_timestamp::date as block_date,
        SUM(amount_usd) as legacy_volume,
        COUNT(*) as legacy_count
    FROM PC_DBT_DB.PROD.FACT_<CHAIN>_P2P_NATIVE_TRANSFERS
    WHERE block_timestamp >= CURRENT_DATE - 30
        AND block_timestamp < CURRENT_DATE
    GROUP BY 1
)
SELECT
    COALESCE(n.block_date, l.block_date) as block_date,
    n.nextgen_volume,
    l.legacy_volume,
    ROUND(100.0 * (n.nextgen_volume - l.legacy_volume) / NULLIF(l.legacy_volume, 0), 2) as volume_diff_pct,
    n.nextgen_count,
    l.legacy_count
FROM nextgen n
FULL OUTER JOIN legacy l ON n.block_date = l.block_date
ORDER BY block_date DESC
LIMIT 30;
```

**Expected:** Volumes should be in the same order of magnitude. Nextgen may be higher because it includes tx-value transfers (legacy only uses trace data from Flipside). Nextgen uses EOA-based P2P detection vs legacy's contract-exclusion approach, so some divergence is expected.

---

## Phase 4: P2P Metrics View Validation

### Step 4.1: Cross-Chain P2P Metrics

Verify the aggregation view returns data:

```sql
SELECT
    block_date,
    chain,
    p2p_native_transfer_volume,
    p2p_token_transfer_volume,
    p2p_transfer_volume,
    p2p_transfer_count
FROM CORE.METRICS.P2P_TRANSFER_METRICS
WHERE chain = '<chain>'
    AND block_date >= CURRENT_DATE - 7
ORDER BY block_date DESC
LIMIT 10;
```

**Expected:** Non-zero values for both native and token P2P volumes. `p2p_transfer_volume` should equal the sum of native + token.

---

## Validation Report Template

```
## P2P Native Transfer Validation: <chain>
Date: YYYY-MM-DD

### Phase 1: Classification
- [ ] labeled_transfer_type shows expected distribution (multiple categories)
- [ ] native_transfer_source has 3 types (trace, gas_fee, tx_value)
- [ ] Gas fee P2P count noted: <count>

### Phase 2: EOA Coverage
- [ ] from_eoa_pct: <value>% (expected >90%)
- [ ] to_eoa_pct: <value>%

### Phase 3: Legacy Comparison
- [ ] Volume diff within expected range (or N/A if no legacy model)
- [ ] Divergence explained: <reason>

### Phase 4: P2P Metrics View
- [ ] vw_p2p_transfer_metrics returns data for chain
- [ ] p2p_transfer_volume = native + token (no double-counting)

### Result: PASS / FAIL
```
