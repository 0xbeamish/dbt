# Validate Transactions Enriched for Chain

Validates `vw_evm_transactions_enriched` and `vw_evm_transactions_labeled` views for a specific chain. Run this after the views are created and compiled to verify gas pricing, label quality, and data integrity.

**Argument:** `$ARGUMENTS` (chain name, e.g., `ethereum`, `arbitrum`)

---

## Setup

```bash
cd ~/dbt/nextgen_dbt
```

**SQL execution:** Use `snow sql -c artemis` for all queries.

**Table locations:**
- Base table: `GOLD.EVM.FACT_TRANSACTIONS`
- Enriched view: `GOLD.EVM.VW_TRANSACTIONS_ENRICHED`
- Labeled view: `GOLD.EVM.VW_TRANSACTIONS_LABELED`
- Chain metadata: `GOLD.CHAINS_METADATA.*` (specifically `gold_chains_metadata` for `gas_token_coingecko_id`)
- Token prices: `GOLD.COINGECKO_TOKEN_PRICES.DAILY_TOKEN_PRICES_BY_ID`
- Protocol contracts: `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS`
- Legacy address labels: `PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD`
- EOA addresses: `CORE.EVM.NATIVE_TRANSFERS` (eoa_addresses model)

---

## Phase 1: Coverage Validation

### Step 1.1: Row Count Comparison

Compare VW_TRANSACTIONS_ENRICHED row count against the base FACT_TRANSACTIONS for this chain. The view uses only LEFT JOINs with no filtering, so counts must be identical.

```sql
SELECT
    'fact_transactions' as source,
    MIN(block_date) as min_date,
    MAX(block_date) as max_date,
    COUNT(DISTINCT block_date) as distinct_dates,
    COUNT(*) as total_rows
FROM GOLD.EVM.FACT_TRANSACTIONS
WHERE chain = '$ARGUMENTS'
  AND block_date >= CURRENT_DATE - 30
UNION ALL
SELECT
    'vw_transactions_enriched',
    MIN(block_date),
    MAX(block_date),
    COUNT(DISTINCT block_date),
    COUNT(*)
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = '$ARGUMENTS'
  AND block_date >= CURRENT_DATE - 30;
```

**Expected:** Identical row counts, identical date ranges, identical distinct date counts. Any difference indicates a JOIN is filtering rows (INNER instead of LEFT) or a fan-out from a bad dimension join.

### Step 1.2: Daily Row Count Comparison (7-Day Window)

Verify zero row drift on a per-day basis between base and enriched:

```sql
SELECT
    base.block_date,
    base.base_rows,
    enriched.enriched_rows,
    base.base_rows - enriched.enriched_rows as row_diff
FROM (
    SELECT block_date, COUNT(*) as base_rows
    FROM GOLD.EVM.FACT_TRANSACTIONS
    WHERE chain = '$ARGUMENTS' AND block_date >= CURRENT_DATE - 7
    GROUP BY block_date
) base
FULL OUTER JOIN (
    SELECT block_date, COUNT(*) as enriched_rows
    FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
    WHERE chain = '$ARGUMENTS' AND block_date >= CURRENT_DATE - 7
    GROUP BY block_date
) enriched ON base.block_date = enriched.block_date
ORDER BY base.block_date DESC;
```

**Expected:** `row_diff = 0` on every row. Any non-zero diff is a bug in the view definition.

### Step 1.3: Date Gap Check

Verify no missing dates in the enriched view's date range:

```sql
WITH date_range AS (
    SELECT MIN(block_date) as min_d, MAX(block_date) as max_d
    FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
    WHERE chain = '$ARGUMENTS'
      AND block_date >= CURRENT_DATE - 90
),
expected_dates AS (
    SELECT DATEADD(day, seq4(), min_d) as expected_date
    FROM date_range, TABLE(GENERATOR(ROWCOUNT => 100))
    WHERE DATEADD(day, seq4(), min_d) <= max_d
),
actual_dates AS (
    SELECT DISTINCT block_date
    FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
    WHERE chain = '$ARGUMENTS'
      AND block_date >= CURRENT_DATE - 90
)
SELECT e.expected_date as missing_date
FROM expected_dates e
LEFT JOIN actual_dates a ON e.expected_date = a.block_date
WHERE a.block_date IS NULL
ORDER BY missing_date
LIMIT 20;
```

**Expected:** Zero rows (no gaps). If gaps exist, they originate in the base table (the view cannot introduce gaps).

---

## Phase 2: Gas Pricing Quality

Gas pricing is the core enrichment. `gas_usd = tx_fee * native_token_price` via `gold_chains_metadata` (for `gas_token_coingecko_id`) joined to `daily_token_prices_by_id` (for `price`).

### Step 2.1: Pricing Coverage

```sql
SELECT
    COUNT(*) as total,
    COUNT_IF(gas_usd IS NOT NULL AND gas_usd > 0) as priced,
    COUNT_IF(gas_usd IS NULL OR gas_usd = 0) as unpriced,
    ROUND(100.0 * COUNT_IF(gas_usd IS NOT NULL AND gas_usd > 0) / COUNT(*), 2) as priced_pct
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = '$ARGUMENTS' AND block_date >= CURRENT_DATE - 7;
```

**Expected:** >84% priced across all chains. Typical: Ethereum/Polygon/Avalanche = 100%, L2s with gas token indirection (Arbitrum ~85%, Optimism ~98%) may be lower due to pricing join path. Mark as HIGH if <80%.

### Step 2.2: Gas USD Sanity

```sql
SELECT
    COUNT(*) as total,
    AVG(gas_usd) as avg_gas_usd,
    MEDIAN(gas_usd) as median_gas_usd,
    MAX(gas_usd) as max_gas_usd,
    MIN(gas_usd) as min_gas_usd,
    COUNT_IF(gas_usd < 0) as negative_count
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = '$ARGUMENTS'
  AND block_date >= CURRENT_DATE - 7
  AND gas_usd IS NOT NULL;
```

**Expected:** No negatives. Typical AVG by chain type:
- L1s: Ethereum ~$0.10, BSC ~$0.02, Polygon ~$0.007, Avalanche ~$0.002
- L2s: Arbitrum ~$0.005, Base ~$0.012, Optimism ~$0.001, Celo ~$0.0003
MAX can be high on Ethereum ($100K+ for complex DeFi) but should be <$10K on L2s. If MAX > $1M, investigate overflow.

### Step 2.3: Native Token Price Spot-Check

Verify the price join is working by comparing against `daily_token_prices_by_id` directly:

```sql
SELECT
    t.block_date,
    t.native_token_price_usd as view_price,
    p.price as direct_price,
    t.native_token_price_usd - p.price as price_diff
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED t
JOIN GOLD.CHAINS_METADATA.GOLD_CHAINS_METADATA cm
    ON t.artemis_chain_id = cm.artemis_chain_id
    AND cm.is_current = TRUE
JOIN GOLD.COINGECKO_TOKEN_PRICES.DAILY_TOKEN_PRICES_BY_ID p
    ON cm.gas_token_coingecko_id = p.coingecko_id
    AND t.block_date = p.date
WHERE t.chain = '$ARGUMENTS'
  AND t.block_date >= CURRENT_DATE - 7
  AND t.block_date < CURRENT_DATE
QUALIFY ROW_NUMBER() OVER (PARTITION BY t.block_date ORDER BY t.transaction_hash) = 1
ORDER BY t.block_date DESC;
```

**Expected:** `price_diff = 0` on every row. Any mismatch means the view's price join is not aligned with the direct lookup.

### Step 2.4: Unpriceable Date Check

Dates where 100% of rows have NULL gas_usd indicate missing pricing data, not a view bug:

```sql
SELECT
    block_date,
    COUNT(*) as total_rows,
    COUNT_IF(gas_usd IS NULL) as null_gas_usd,
    ROUND(100.0 * COUNT_IF(gas_usd IS NULL) / COUNT(*), 2) as null_pct
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = '$ARGUMENTS'
  AND block_date >= CURRENT_DATE - 30
GROUP BY block_date
HAVING COUNT_IF(gas_usd IS NULL) > 0
ORDER BY block_date DESC
LIMIT 20;
```

**Expected:** Zero rows (all dates fully priced). If rows appear with `null_pct = 100.0`, the native token pricing data is missing for those dates. Investigate in Phase 6.1.

---

## Phase 2b: Legacy Anchor

Compare the enriched view output against the legacy `FACT_$ARGUMENTS_TRANSACTIONS_V2` table to verify the replacement produces equivalent results. If no legacy table exists for this chain, skip this phase and note in the report.

First, check the legacy table exists:

```sql
SELECT table_name, row_count, last_altered
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD'
  AND table_name = 'FACT_$ARGUMENTS_TRANSACTIONS_V2'
LIMIT 1;
```

If not found (chain may use a different naming convention), try:

```sql
SELECT table_name FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD' AND table_name ILIKE '%$ARGUMENTS%TRANSACTION%V2%'
LIMIT 5;
```

If no legacy table exists, skip this phase. Note "No legacy table found" in the report.

### Step 2b.1: Daily Transaction Count Comparison

```sql
SELECT
    COALESCE(n.block_date, l.raw_date) as dt,
    n.nextgen_txns,
    l.legacy_txns,
    n.nextgen_txns - l.legacy_txns as txn_diff,
    ROUND(100.0 * ABS(n.nextgen_txns - l.legacy_txns) / NULLIF(l.legacy_txns, 0), 2) as pct_diff
FROM (
    SELECT block_date, COUNT(*) as nextgen_txns
    FROM GOLD.EVM.FACT_TRANSACTIONS
    WHERE chain = '$ARGUMENTS' AND block_date >= CURRENT_DATE - 7 AND block_date < CURRENT_DATE
    GROUP BY 1
) n
FULL OUTER JOIN (
    SELECT raw_date, COUNT(*) as legacy_txns
    FROM PC_DBT_DB.PROD.FACT_$ARGUMENTS_TRANSACTIONS_V2
    WHERE raw_date >= CURRENT_DATE - 7 AND raw_date < CURRENT_DATE
    GROUP BY 1
) l ON n.block_date = l.raw_date
ORDER BY dt DESC;
```

**Expected:** `pct_diff < 5%` on all days. Minor differences are expected from source timing (legacy uses Flipside with different batch windows). Large differences (>10%) indicate missing data on one side.

### Step 2b.2: Daily Gas Fees (USD) Comparison

```sql
SELECT
    COALESCE(n.block_date, l.raw_date) as dt,
    ROUND(n.nextgen_gas_usd, 2) as nextgen_gas_usd,
    ROUND(l.legacy_gas_usd, 2) as legacy_gas_usd,
    ROUND(n.nextgen_gas_usd - l.legacy_gas_usd, 2) as usd_diff,
    ROUND(100.0 * ABS(n.nextgen_gas_usd - l.legacy_gas_usd) / NULLIF(l.legacy_gas_usd, 0), 2) as pct_diff
FROM (
    SELECT t.block_date,
        SUM(t.tx_fee * p.price) as nextgen_gas_usd
    FROM GOLD.EVM.FACT_TRANSACTIONS t
    LEFT JOIN GOLD.CHAINS_METADATA.CHAINS c
        ON t.artemis_chain_id = c.artemis_chain_id AND c.is_current = true
    LEFT JOIN GOLD.COINGECKO_TOKEN_PRICES.DAILY_TOKEN_PRICES_BY_ID p
        ON c.gas_token_coingecko_id = p.coingecko_id AND t.block_date = p.date
    WHERE t.chain = '$ARGUMENTS' AND t.block_date >= CURRENT_DATE - 7 AND t.block_date < CURRENT_DATE
    GROUP BY 1
) n
FULL OUTER JOIN (
    SELECT raw_date, SUM(gas_usd) as legacy_gas_usd
    FROM PC_DBT_DB.PROD.FACT_$ARGUMENTS_TRANSACTIONS_V2
    WHERE raw_date >= CURRENT_DATE - 7 AND raw_date < CURRENT_DATE
    GROUP BY 1
) l ON n.block_date = l.raw_date
ORDER BY dt DESC;
```

**Expected:** `pct_diff < 5%` on all days. Differences come from:
- Pricing source (nextgen uses `daily_token_prices_by_id`, legacy uses `get_coingecko_price_with_latest` macro) — typically <1% drift
- Transaction count differences (source timing) — proportional to Step 2b.1 diff
- If `pct_diff > 10%` on a day where txn counts match, the pricing join may be wrong

### Step 2b.3: Daily DAU Comparison

```sql
SELECT
    COALESCE(n.block_date, l.raw_date) as dt,
    n.nextgen_dau,
    l.legacy_dau,
    n.nextgen_dau - l.legacy_dau as dau_diff,
    ROUND(100.0 * ABS(n.nextgen_dau - l.legacy_dau) / NULLIF(l.legacy_dau, 0), 2) as pct_diff
FROM (
    SELECT block_date, COUNT(DISTINCT from_address) as nextgen_dau
    FROM GOLD.EVM.FACT_TRANSACTIONS
    WHERE chain = '$ARGUMENTS' AND block_date >= CURRENT_DATE - 7 AND block_date < CURRENT_DATE
    GROUP BY 1
) n
FULL OUTER JOIN (
    SELECT raw_date, COUNT(DISTINCT from_address) as legacy_dau
    FROM PC_DBT_DB.PROD.FACT_$ARGUMENTS_TRANSACTIONS_V2
    WHERE raw_date >= CURRENT_DATE - 7 AND raw_date < CURRENT_DATE
    GROUP BY 1
) l ON n.block_date = l.raw_date
ORDER BY dt DESC;
```

**Expected:** `pct_diff < 5%`. DAU should track closely since both sources are counting distinct senders from the same chain. Differences reflect source completeness.

### Step 2b.4: Top Apps Comparison

```sql
WITH nextgen_apps AS (
    SELECT
        tl.artemis_application_id as app,
        COUNT(*) as nextgen_txns
    FROM GOLD.EVM.FACT_TRANSACTIONS t
    LEFT JOIN PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD tl
        ON t.to_address = tl.address AND t.chain = tl.chain
    WHERE t.chain = '$ARGUMENTS' AND t.block_date >= CURRENT_DATE - 3 AND t.block_date < CURRENT_DATE
        AND tl.artemis_application_id IS NOT NULL
    GROUP BY 1
),
legacy_apps AS (
    SELECT app, COUNT(*) as legacy_txns
    FROM PC_DBT_DB.PROD.FACT_$ARGUMENTS_TRANSACTIONS_V2
    WHERE raw_date >= CURRENT_DATE - 3 AND raw_date < CURRENT_DATE
        AND app IS NOT NULL
    GROUP BY 1
)
SELECT
    COALESCE(n.app, l.app) as app,
    n.nextgen_txns,
    l.legacy_txns,
    CASE
        WHEN n.nextgen_txns IS NULL THEN 'LEGACY ONLY'
        WHEN l.legacy_txns IS NULL THEN 'NEXTGEN ONLY'
        ELSE 'BOTH'
    END as presence
FROM nextgen_apps n
FULL OUTER JOIN legacy_apps l ON n.app = l.app
ORDER BY COALESCE(n.nextgen_txns, 0) + COALESCE(l.legacy_txns, 0) DESC
LIMIT 20;
```

**Expected:** Top apps should appear in both columns with similar counts. Both systems join the same `DIM_ALL_ADDRESSES_LABELED_GOLD` table, so app labels should match exactly. Count differences come from the underlying transaction count differences (Step 2b.1). If a top app appears as 'LEGACY ONLY' or 'NEXTGEN ONLY', investigate the join keys.

### Step 2b.5: Category Distribution Comparison

```sql
WITH nextgen_cats AS (
    SELECT
        CASE
            WHEN tl.artemis_category_id IS NOT NULL THEN tl.artemis_category_id
            WHEN t.input_data = '0x' AND t.value > 0 AND t.to_address IS NOT NULL THEN 'EOA'
            ELSE NULL
        END as category,
        COUNT(*) as nextgen_txns
    FROM GOLD.EVM.FACT_TRANSACTIONS t
    LEFT JOIN PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD tl
        ON t.to_address = tl.address AND t.chain = tl.chain
    WHERE t.chain = '$ARGUMENTS' AND t.block_date >= CURRENT_DATE - 3 AND t.block_date < CURRENT_DATE
    GROUP BY 1
),
legacy_cats AS (
    SELECT category, COUNT(*) as legacy_txns
    FROM PC_DBT_DB.PROD.FACT_$ARGUMENTS_TRANSACTIONS_V2
    WHERE raw_date >= CURRENT_DATE - 3 AND raw_date < CURRENT_DATE
    GROUP BY 1
)
SELECT
    COALESCE(n.category, l.category) as category,
    n.nextgen_txns,
    l.legacy_txns,
    ROUND(100.0 * n.nextgen_txns / SUM(n.nextgen_txns) OVER(), 2) as nextgen_pct,
    ROUND(100.0 * l.legacy_txns / SUM(l.legacy_txns) OVER(), 2) as legacy_pct
FROM nextgen_cats n
FULL OUTER JOIN legacy_cats l ON COALESCE(n.category, 'NULL') = COALESCE(l.category, 'NULL')
ORDER BY COALESCE(n.nextgen_txns, 0) DESC;
```

**Expected:** Category percentages should be within a few points of each other. Key difference: legacy uses `dim_all_addresses_labeled_silver` (slightly different priority waterfall than `_gold`), so minor label differences are expected. The EOA fallback logic should produce comparable results — both use `input_data = '0x' AND value > 0`.

---

## Phase 3: Label Quality (VW_TRANSACTIONS_LABELED)

Labels come from the labeled view layer, which adds address labels from `DIM_ALL_ADDRESSES_LABELED_GOLD` and EOA detection from `eoa_addresses`.

### Step 3.1: Label Coverage

```sql
SELECT
    COUNT(*) as total,
    COUNT_IF(app IS NOT NULL) as has_app,
    ROUND(100.0 * COUNT_IF(app IS NOT NULL) / COUNT(*), 2) as app_pct,
    COUNT_IF(category IS NOT NULL) as has_category,
    ROUND(100.0 * COUNT_IF(category IS NOT NULL) / COUNT(*), 2) as category_pct,
    COUNT_IF(friendly_name IS NOT NULL) as has_friendly_name,
    ROUND(100.0 * COUNT_IF(friendly_name IS NOT NULL) / COUNT(*), 2) as friendly_name_pct
FROM GOLD.EVM.VW_TRANSACTIONS_LABELED
WHERE chain = '$ARGUMENTS' AND block_date >= CURRENT_DATE - 3;
```

**Expected:** `app_pct` varies widely by chain — ranges from 0.2% (Celo) to 57% (Polygon). `category_pct` should be higher than `app_pct` because EOA fallback adds 'EOA' for simple transfers. Typical ranges:
- High label coverage: Polygon ~57%, Arbitrum ~36%
- Medium: BSC ~22%, Ethereum ~20%, Avalanche ~14%
- Low: Base ~11%, Optimism ~2%, Celo ~0.2%

If `app_pct = 0%` for a chain that should have labels, the address label join is broken — investigate in Phase 6.2. Low coverage on newer or smaller chains is expected (reflects dim coverage, not a view bug).

### Step 3.2: Top Apps by Transaction Count

```sql
SELECT
    app,
    friendly_name,
    COUNT(*) as txn_count,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.VW_TRANSACTIONS_LABELED
WHERE chain = '$ARGUMENTS'
  AND block_date >= CURRENT_DATE - 3
  AND app IS NOT NULL
GROUP BY 1, 2
ORDER BY txn_count DESC
LIMIT 20;
```

**Expected:** Recognizable protocols (e.g., Uniswap, Aave, OpenSea for Ethereum; PancakeSwap for BSC). If only obscure or unknown apps appear, the label join may be matching on the wrong chain.

### Step 3.3: Category Distribution

```sql
SELECT
    category,
    COUNT(*) as txn_count,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.VW_TRANSACTIONS_LABELED
WHERE chain = '$ARGUMENTS' AND block_date >= CURRENT_DATE - 3
GROUP BY 1
ORDER BY txn_count DESC;
```

**Expected:** Distribution should include DeFi, NFT, Gaming, Bridge, EOA, NULL. 'EOA' should be a substantial portion (simple native transfers). NULL is expected for unlabeled contract interactions.

### Step 3.4: EOA Detection Verification

Cross-check `is_simple_transfer` (from the enriched view) against the raw conditions:

```sql
SELECT
    is_simple_transfer,
    COUNT(*) as cnt,
    COUNT_IF(input_data = '0x' AND value > 0 AND to_address IS NOT NULL) as meets_eoa_conditions,
    COUNT_IF(input_data != '0x' OR value = 0 OR to_address IS NULL) as does_not_meet_conditions
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = '$ARGUMENTS' AND block_date = CURRENT_DATE - 1
GROUP BY 1
ORDER BY 1;
```

**Expected:**
- `is_simple_transfer = TRUE` rows should have `meets_eoa_conditions = cnt` and `does_not_meet_conditions = 0`.
- `is_simple_transfer = FALSE` rows should have `does_not_meet_conditions = cnt` and `meets_eoa_conditions = 0`.
Any mismatch indicates a logic error in the `is_simple_transfer` computation.

### Step 3.5: EOA Wallet Verification

Check `is_from_wallet` / `is_to_wallet` rates from the `eoa_addresses` join:

```sql
SELECT
    COUNT(*) as total,
    COUNT_IF(is_from_wallet) as from_wallet_count,
    ROUND(100.0 * COUNT_IF(is_from_wallet) / COUNT(*), 2) as from_wallet_pct,
    COUNT_IF(is_to_wallet) as to_wallet_count,
    ROUND(100.0 * COUNT_IF(is_to_wallet) / COUNT(*), 2) as to_wallet_pct
FROM GOLD.EVM.VW_TRANSACTIONS_LABELED
WHERE chain = '$ARGUMENTS' AND block_date >= CURRENT_DATE - 3;
```

**Expected:** `is_from_wallet` should be very high (most transaction senders are EOAs). `is_to_wallet` should be lower (many transactions are to contracts). If `from_wallet_pct < 50%`, the eoa_addresses join may be broken or the table is incomplete for this chain.

---

## Phase 4: Data Integrity

### Step 4.1: NULL Checks on Critical Columns

```sql
SELECT
    COUNT(*) as total,
    COUNT_IF(transaction_hash IS NULL) as null_tx_hash,
    COUNT_IF(block_date IS NULL) as null_block_date,
    COUNT_IF(from_address IS NULL) as null_from_address,
    COUNT_IF(tx_fee IS NULL) as null_tx_fee,
    COUNT_IF(chain IS NULL) as null_chain,
    COUNT_IF(artemis_chain_id IS NULL) as null_chain_id,
    COUNT_IF(block_timestamp IS NULL) as null_block_timestamp,
    COUNT_IF(source_row_hash IS NULL) as null_source_row_hash
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = '$ARGUMENTS' AND block_date >= CURRENT_DATE - 3;
```

**Expected:** All NULL counts = 0. These are base table columns passed through by the view -- NULLs here would indicate upstream data quality issues.

### Step 4.2: Address Validation

```sql
SELECT
    COUNT(*) as total,
    COUNT_IF(LENGTH(from_address) != 42) as bad_from_length,
    COUNT_IF(to_address IS NOT NULL AND LENGTH(to_address) != 42) as bad_to_length,
    COUNT_IF(to_address IS NULL) as null_to_address_contract_deployments
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = '$ARGUMENTS' AND block_date >= CURRENT_DATE - 3;
```

**Expected:** `bad_from_length = 0`, `bad_to_length = 0`. `null_to_address_contract_deployments > 0` is normal (contract deployment transactions have NULL `to_address`).

### Step 4.3: Protocol Contracts Join Verification

Spot-check that known contract addresses have `to_protocol_code` populated:

```sql
SELECT
    to_address,
    to_protocol_code,
    to_contract_type,
    to_contract_subtype,
    COUNT(*) as txn_count
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = '$ARGUMENTS'
  AND block_date >= CURRENT_DATE - 3
  AND to_protocol_code IS NOT NULL
GROUP BY 1, 2, 3, 4
ORDER BY txn_count DESC
LIMIT 20;
```

**Expected:** Well-known protocol contracts (Uniswap routers, Aave lending pools, etc.) should appear with correct `to_protocol_code`. If zero rows returned, the protocol_contracts join is broken.

Also verify the from-address side:

```sql
SELECT
    from_address,
    from_protocol_code,
    from_contract_type,
    COUNT(*) as txn_count
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = '$ARGUMENTS'
  AND block_date >= CURRENT_DATE - 3
  AND from_protocol_code IS NOT NULL
GROUP BY 1, 2, 3
ORDER BY txn_count DESC
LIMIT 20;
```

**Expected:** Some from_addresses should be labeled (contracts calling other contracts, relayers, etc.). If zero rows, the from-address protocol_contracts join may be broken.

---

## Phase 5: Performance & Pipeline Health

### Step 5.1: View Compile Check

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt compile -s vw_evm_transactions_enriched vw_evm_transactions_labeled
```

**Expected:** Both models compile without errors. Check compiled SQL at `target/compiled/nextgen_dbt/models/core/evm/vw_evm_transactions_enriched.sql` and `target/compiled/nextgen_dbt/models/core/evm/vw_evm_transactions_labeled.sql` to verify the JOIN structure.

### Step 5.2: Query Performance

Run a single-chain, single-day query and verify partition pruning. The base table is clustered on `(artemis_chain_id, block_date)` -- both predicates should prune:

```sql
SELECT COUNT(*), SUM(gas_usd)
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = '$ARGUMENTS' AND block_date = CURRENT_DATE - 1;
```

After running, check the query profile in Snowflake UI:
- **TableScan** should show significant partition pruning (e.g., "Partitions scanned: 50 out of 100,000")
- If no pruning occurs, the `chain` predicate may not be pushed through the view to the base table's `artemis_chain_id` cluster key

### Step 5.3: Data Freshness

```sql
SELECT
    MAX(block_date) as max_date,
    DATEDIFF(day, MAX(block_date), CURRENT_DATE) as days_behind,
    CASE
        WHEN DATEDIFF(day, MAX(block_date), CURRENT_DATE) <= 2 THEN 'OK'
        WHEN DATEDIFF(day, MAX(block_date), CURRENT_DATE) <= 5 THEN 'STALE'
        ELSE 'VERY STALE'
    END as freshness_status
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = '$ARGUMENTS';
```

**Expected:** `freshness_status = 'OK'` (max_date within 1-2 days of CURRENT_DATE). The view reads from the base table, so staleness reflects base table ingestion health.

---

## Phase 6: Root Cause Diagnosis

**This phase runs ONLY when earlier phases detected issues.** For each issue found, trace the root cause using the decision trees below. Skip this phase entirely if all prior phases passed.

### 6.1: NULL gas_usd (missing pricing data)

When Step 2.1 shows low pricing coverage or Step 2.4 shows dates with 100% NULL gas_usd:

```sql
-- Step 1: Verify chain metadata has gas_token_coingecko_id
SELECT
    chain,
    artemis_chain_id,
    gas_token_coingecko_id,
    native_token_symbol,
    is_current
FROM GOLD.CHAINS_METADATA.GOLD_CHAINS_METADATA
WHERE chain = '$ARGUMENTS' AND is_current = TRUE;
```

```sql
-- Step 2: Check if pricing data exists for the gas token
SELECT
    coingecko_id,
    MIN(date) as first_price_date,
    MAX(date) as last_price_date,
    COUNT(*) as total_price_days
FROM GOLD.COINGECKO_TOKEN_PRICES.DAILY_TOKEN_PRICES_BY_ID
WHERE coingecko_id = (
    SELECT gas_token_coingecko_id
    FROM GOLD.CHAINS_METADATA.GOLD_CHAINS_METADATA
    WHERE chain = '$ARGUMENTS' AND is_current = TRUE
)
GROUP BY 1;
```

```sql
-- Step 3: Check for specific missing dates
SELECT p.date as priced_date, t.block_date as txn_date,
    CASE WHEN p.date IS NULL THEN 'MISSING PRICE' ELSE 'HAS PRICE' END as status
FROM (
    SELECT DISTINCT block_date
    FROM GOLD.EVM.FACT_TRANSACTIONS
    WHERE chain = '$ARGUMENTS' AND block_date >= CURRENT_DATE - 30
) t
LEFT JOIN GOLD.COINGECKO_TOKEN_PRICES.DAILY_TOKEN_PRICES_BY_ID p
    ON p.coingecko_id = (
        SELECT gas_token_coingecko_id
        FROM GOLD.CHAINS_METADATA.GOLD_CHAINS_METADATA
        WHERE chain = '$ARGUMENTS' AND is_current = TRUE
    )
    AND p.date = t.block_date
WHERE p.date IS NULL
ORDER BY t.block_date DESC
LIMIT 20;
```

**Decision tree:**
- `gas_token_coingecko_id` is NULL -> chain metadata is incomplete. Fix: update `chains_seed.csv` with the correct CoinGecko ID.
- `gas_token_coingecko_id` exists but `daily_token_prices_by_id` has no rows -> CoinGecko pricing pipeline hasn't ingested this token. Upstream issue.
- Pricing exists but stops before recent dates -> CoinGecko pricing pipeline is stale. Upstream issue.
- Pricing exists and covers the dates but gas_usd is still NULL -> the view's JOIN condition is wrong. Check compiled SQL.

### 6.2: Label Join Failure (all labels NULL)

When Step 3.1 shows `app_pct = 0%` or all labels are NULL:

```sql
-- Step 1: Check if address labels exist for this chain
SELECT
    chain,
    COUNT(*) as label_count,
    COUNT(DISTINCT address) as distinct_addresses
FROM PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD
WHERE chain = '$ARGUMENTS'
LIMIT 1;
```

```sql
-- Step 2: Check chain name mapping
-- The labeled view joins on chain = chain. Verify the chain name matches between base table and labels dim.
SELECT DISTINCT t.chain as txn_chain, l.chain as label_chain
FROM GOLD.EVM.FACT_TRANSACTIONS t
LEFT JOIN PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD l
    ON t.to_address = l.address
    AND t.chain = l.chain
WHERE t.chain = '$ARGUMENTS'
  AND t.block_date = CURRENT_DATE - 1
  AND l.address IS NOT NULL
LIMIT 10;
```

**Decision tree:**
- Label dim has zero rows for this chain -> chain name mismatch (e.g., 'bsc' vs 'bnb'). Check how the chain is named in the labels dim.
- Label dim has rows but join produces no matches -> `to_address` case mismatch (nextgen lowercases, legacy may not). Check if `LOWER()` is needed.
- Label dim has rows and join works for some -> labels are working, coverage is just low for this chain (expected for newer chains).

### 6.3: Row Count Mismatch (base vs enriched)

When Step 1.1 or 1.2 shows different row counts between base and enriched:

```sql
-- Check if any JOINs are filtering rows (INNER instead of LEFT)
-- Run on a small date range to diagnose
SELECT
    COUNT(*) as base_rows,
    COUNT(cm.artemis_chain_id) as has_chain_metadata,
    COUNT(p.price) as has_price,
    COUNT(pc_to.protocol_code) as has_to_protocol,
    COUNT(pc_from.protocol_code) as has_from_protocol
FROM GOLD.EVM.FACT_TRANSACTIONS t
LEFT JOIN GOLD.CHAINS_METADATA.GOLD_CHAINS_METADATA cm
    ON t.artemis_chain_id = cm.artemis_chain_id
    AND cm.is_current = TRUE
LEFT JOIN GOLD.COINGECKO_TOKEN_PRICES.DAILY_TOKEN_PRICES_BY_ID p
    ON cm.gas_token_coingecko_id = p.coingecko_id
    AND t.block_date = p.date
LEFT JOIN GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS pc_to
    ON t.to_address = pc_to.contract_address
    AND t.artemis_chain_id = pc_to.artemis_chain_id
    AND pc_to.is_current = TRUE
LEFT JOIN GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS pc_from
    ON t.from_address = pc_from.contract_address
    AND t.artemis_chain_id = pc_from.artemis_chain_id
    AND pc_from.is_current = TRUE
WHERE t.chain = '$ARGUMENTS' AND t.block_date = CURRENT_DATE - 1;
```

**Decision tree:**
- If `base_rows` matches the base table count and enriched count differs -> a JOIN in the view is INNER instead of LEFT. Fix the view SQL.
- If a dimension join causes fan-out (one address maps to multiple protocol_contracts rows with `is_current = TRUE`) -> dimension has duplicates. Investigate and deduplicate the dim.

### 6.4: Performance Issues (no partition pruning)

When Step 5.2 shows full table scan:

```sql
-- Verify the view passes chain predicate through to base table
-- Check that chain = '$ARGUMENTS' translates to artemis_chain_id filter
SELECT DISTINCT artemis_chain_id
FROM GOLD.EVM.FACT_TRANSACTIONS
WHERE chain = '$ARGUMENTS'
LIMIT 1;
```

**Decision tree:**
- View uses `chain` column but base table is clustered on `artemis_chain_id` -> Snowflake may not push the predicate through. The view should expose both columns so users can filter on either.
- View has window functions or QUALIFY clauses -> these prevent predicate pushdown. Simple views (SELECT + JOIN only) allow full pushdown.
- Missing `block_date` in WHERE clause -> only half the cluster key is being used. Both `chain` and `block_date` are needed for optimal pruning.

---

## Phase 7: Triage Summary

**Generate this section ONLY when Phase 6 identified issues.** For each issue, produce a triage entry:

```markdown
### Issue: <one-line description>

| Field | Value |
|-------|-------|
| **Severity** | CRITICAL / HIGH / LOW |
| **Chain** | $ARGUMENTS |
| **Root Cause** | <diagnosis from Phase 6> |
| **Impact** | <what downstream consumers see -- enriched views feed ez_metrics pipelines> |
| **Fix Type** | Code change / Operational (dbt run) / Seed update / Upstream (pricing/ingestion) |
| **Fix Command** | `<exact command or code change needed>` |
| **Verification** | `<query to confirm the fix worked>` |
```

**Severity guide:**
- **CRITICAL:** gas_usd is NULL for all rows (pricing completely broken) or row count mismatch (data loss)
- **HIGH:** Pricing coverage <95%, label join completely broken, performance preventing practical use
- **LOW:** Minor pricing gaps on old dates, low label coverage (expected for newer chains), cosmetic issues

**Downstream cascade note:** The enriched/labeled views feed `get_fundamental_data_for_chain*` macros which produce `ez_{chain}_metrics*` models. Pricing issues cascade to `fees` and `avg_txn_fee` metrics. Label issues cascade to `by_application`, `by_category`, and `by_subcategory` breakdowns.

---

## Validation Report

Save to: `nextgen_dbt/documentation/migration_validation_reports/transactions_enriched/$ARGUMENTS_transactions_enriched_validation.md`

```markdown
# Transactions Enriched Validation: <CHAIN>

**Date:** YYYY-MM-DD
**Status:** PASS / FAIL

## Coverage
- Date range: <min> to <max> (<N> days)
- Total rows (30-day window): <N> base / <N> enriched (should be identical)
- Daily row diff: 0 on all days / <describe discrepancies>
- Date gaps: None / <list>

## Gas Pricing
- Priced: <pct>% (<N> priced / <N> total, 7-day window)
- AVG gas_usd: $<value>
- MEDIAN gas_usd: $<value>
- MAX gas_usd: $<value>
- Negative gas_usd: <N> (should be 0)
- Native token price verification: MATCH / MISMATCH
- Unpriceable dates: None / <list>

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: <pct>%
- Category coverage: <pct>%
- Top apps: <top 5 list>
- Category distribution: DeFi <pct>%, NFT <pct>%, EOA <pct>%, NULL <pct>%, ...
- EOA detection: is_simple_transfer logic verified / mismatch found
- EOA wallet rates: is_from_wallet <pct>%, is_to_wallet <pct>%

## Data Integrity
- NULL critical columns: All clean / <list issues>
- Address validation: Clean / <list issues>
- Protocol contracts join: Verified / <list issues>

## Pipeline Health
- View compile: PASS / FAIL
- Query performance: Partition pruning verified / full scan detected
- Data freshness: <max_date> (<N> days behind) -- OK / STALE / VERY STALE

## Triage (if issues found)

For each issue, include:

| Field | Value |
|-------|-------|
| **Severity** | CRITICAL / HIGH / LOW |
| **Root Cause** | <one-line diagnosis from Phase 6> |
| **Impact** | <what downstream consumers see> |
| **Fix Type** | Code change / Operational (dbt run) / Seed update / Upstream |
| **Fix Command** | `<exact command needed>` |
| **Verification** | `<query to confirm the fix worked>` |
```

### Updating Existing Reports

Before writing the report, check if a validation report already exists at the target path. If one exists:

1. **Read the existing report** to understand previous validation state
2. **Add a "Revision History" section** at the top of the report tracking each validation run:
   ```markdown
   ## Revision History
   | Date | Status | Notes |
   |------|--------|-------|
   | YYYY-MM-DD | PASS | Re-validated after pricing fix |
   | YYYY-MM-DD | PASS | Initial validation |
   ```
3. **Compare key metrics** between the previous and current run:
   - Pricing coverage delta
   - Label coverage delta
   - Any new issues or resolved issues
4. **Update all sections** with current data -- do not append, replace the metrics with fresh numbers
5. **Note what changed** in a "Changes Since Last Validation" section if the re-run was triggered by a specific change
