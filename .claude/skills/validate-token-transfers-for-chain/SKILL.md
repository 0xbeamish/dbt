---
name: validate-token-transfers-for-chain
description: Use when validating fact_evm_token_transfers output for a chain — checks coverage vs decoded_events, transfer category breakdown, pricing coverage, data integrity, duplicates, legacy comparison, and labeled view quality.
---

# Validate Token Transfers for Chain

Validates `fact_evm_token_transfers` output for a specific chain after onboarding or full refresh. Run this after enabling a chain in `token_transfers_enabled_chains()` and running the model.

**Prerequisite:** The chain must already be validated in decoded_events (`/validate-decoded-events-for-chain`).

**Argument:** `$ARGUMENTS` (chain name, e.g., `tempo`, `ethereum`)

---

## Setup

```bash
cd ~/dbt/nextgen_dbt
```

**SQL execution:** Use `snow sql -c artemis` for all queries.

**Table locations:**
- Nextgen core tables: `GOLD.EVM.<TABLE>` (e.g., `GOLD.EVM.TOKEN_TRANSFERS`, `GOLD.EVM.DECODED_EVENTS`, `GOLD.EVM.FACT_EVENTS`)
- Nextgen views: `GOLD.EVM.VW_*` (e.g., `GOLD.EVM.VW_TOKEN_TRANSFERS_ENRICHED`)
- Nextgen dimensions: `GOLD.EVENTS_METADATA.EVENTS`, `GOLD.CHAINS_METADATA.*`
- Nextgen registry: `CORE.REGISTRY.METADATA_RECENCY`
- Legacy tables: `PC_DBT_DB.PROD.FACT_<CHAIN>_<TYPE>` (e.g., `PC_DBT_DB.PROD.FACT_TEMPO_TOKEN_TRANSFERS`, `PC_DBT_DB.PROD.FACT_TEMPO_STABLECOIN_TRANSFERS`)
- Legacy models live in `~/dbt/models/staging/<chain>/` with names like `fact_<chain>_token_transfers.sql` — no clear organization, chain name is always in the model name

---

## Phase 1: Coverage Validation

### Step 1.1: Date Range and Row Counts

Compare token_transfers against its upstream (decoded_events filtered to token_transfer category):

```sql
SELECT
    'decoded_events (token_transfer)' as source,
    MIN(block_date) as min_date,
    MAX(block_date) as max_date,
    COUNT(DISTINCT block_date) as distinct_dates,
    COUNT(*) as total_rows
FROM GOLD.EVM.DECODED_EVENTS de
INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
    ON de.topic_0 = ed.topic_zero
    AND de.indexed_topic_count = ed.indexed_topic_count
    AND ed.is_current = TRUE
WHERE de.chain = '<chain>'
    AND ed.event_category = 'token_transfer'
UNION ALL
SELECT
    'token_transfers',
    MIN(block_date),
    MAX(block_date),
    COUNT(DISTINCT block_date),
    COUNT(*)
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>';
```

**Expected:** Same date range, same date count. Token transfer rows <= decoded source rows (zero-value/null extractions are filtered out).

### Step 1.2: Daily Row Count Comparison (Recent Window)

```sql
SELECT
    de.block_date,
    de.upstream_rows,
    tt.transfer_rows,
    de.upstream_rows - tt.transfer_rows as extraction_filtered
FROM (
    SELECT de.block_date, COUNT(*) as upstream_rows
    FROM GOLD.EVM.DECODED_EVENTS de
    INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
        ON de.topic_0 = ed.topic_zero
        AND de.indexed_topic_count = ed.indexed_topic_count
        AND ed.is_current = TRUE
    WHERE de.chain = '<chain>'
        AND ed.event_category = 'token_transfer'
        AND de.block_date >= CURRENT_DATE - 7
    GROUP BY de.block_date
) de
LEFT JOIN (
    SELECT block_date, COUNT(*) as transfer_rows
    FROM GOLD.EVM.TOKEN_TRANSFERS
    WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 7
    GROUP BY block_date
) tt ON de.block_date = tt.block_date
ORDER BY de.block_date DESC;
```

**Expected:** `extraction_filtered >= 0` on all rows (some events produce NULL/zero amounts and are filtered). The filtered count should be a small percentage.

### Step 1.3: Date Gap Check

```sql
WITH date_range AS (
    SELECT MIN(block_date) as min_d, MAX(block_date) as max_d
    FROM GOLD.EVM.TOKEN_TRANSFERS WHERE chain = '<chain>'
),
expected_dates AS (
    SELECT DATEADD(day, seq4(), min_d) as expected_date
    FROM date_range, TABLE(GENERATOR(ROWCOUNT => 3000))
    WHERE DATEADD(day, seq4(), min_d) <= max_d
),
actual_dates AS (
    SELECT DISTINCT block_date FROM GOLD.EVM.TOKEN_TRANSFERS WHERE chain = '<chain>'
)
SELECT e.expected_date as missing_date
FROM expected_dates e
LEFT JOIN actual_dates a ON e.expected_date = a.block_date
WHERE a.block_date IS NULL
ORDER BY missing_date
LIMIT 20;
```

**Expected:** Zero rows (no gaps), or gaps matching decoded_events upstream gaps.

---

## Phase 2: Extraction Quality

### Step 2.1: Transfer Category Distribution

```sql
SELECT
    transfer_category,
    COUNT(*) as cnt,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3
GROUP BY 1
ORDER BY cnt DESC;
```

**Expected:** `transfer` should dominate. `mint` and `burn` present but small percentage.

### Step 2.2: Event Type Distribution

Note: `event_type` is NOT on the base `TOKEN_TRANSFERS` table — it lives on the enriched view. Use `VW_TOKEN_TRANSFERS_ENRICHED`:

```sql
SELECT
    event_type,
    event_name,
    COUNT(*) as cnt,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.VW_TOKEN_TRANSFERS_ENRICHED
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3
GROUP BY 1, 2
ORDER BY cnt DESC
LIMIT 10;
```

**Expected:** `erc20_transfer` / `Transfer` should dominate. Other types (nonstandard_mint, nonstandard_burn, tether_nonstandard_mint, tether_nonstandard_burn, compound_nonstandard_mint) present if the chain has them.

### Step 2.3: Transfer Classification Distribution

Note: `transfer_classification` is NOT on the base `TOKEN_TRANSFERS` table — it lives on the enriched view. Use `VW_TOKEN_TRANSFERS_ENRICHED`:

```sql
SELECT
    transfer_classification,
    COUNT(*) as cnt,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.VW_TOKEN_TRANSFERS_ENRICHED
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3
GROUP BY 1
ORDER BY cnt DESC;
```

**Expected:** `transfer` dominates. `mint`, `burn`, `reserve_release`, `reserve_deposit`, `bridge_inflow`, `bridge_outflow` present based on chain activity.

### Step 2.4: Dim Rejoin Verification

Verify token_transfers' event_name/event_type align with the current dim classification. Note: `event_type` is on the enriched view, not the base table:

```sql
SELECT
    tt.topic_0,
    tt.event_name as tt_event_name,
    tt.event_type as tt_event_type,
    ed.event_name as dim_event_name,
    ed.event_type as dim_event_type,
    ed.event_category as dim_event_category,
    COUNT(*) as row_count
FROM GOLD.EVM.VW_TOKEN_TRANSFERS_ENRICHED tt
INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
    ON tt.topic_0 = ed.topic_zero
    AND ed.is_current = TRUE
WHERE tt.chain = '<chain>'
    AND tt.block_date >= CURRENT_DATE - 3
    AND (tt.event_name != ed.event_name OR tt.event_type != ed.event_type)
GROUP BY 1, 2, 3, 4, 5, 6
ORDER BY row_count DESC
LIMIT 10;
```

**Expected:** Zero rows — token_transfers' event_name and event_type should match the dim exactly (both come from the same dim join at materialization time). Mismatches indicate stale data from a dim reclassification that hasn't been re-processed yet.

### Step 2.5: Unrecognized Event Types in Extraction Config

Verify all event_types in the data have extraction rules. Note: `event_type` is on the enriched view, not the base table:

```sql
SELECT
    event_type,
    COUNT(*) as cnt
FROM GOLD.EVM.VW_TOKEN_TRANSFERS_ENRICHED
WHERE chain = '<chain>'
    AND block_date >= CURRENT_DATE - 3
    AND event_type NOT IN ('erc20_transfer', 'nonstandard_mint', 'nonstandard_burn', 'tether_nonstandard_mint', 'tether_nonstandard_burn', 'compound_nonstandard_mint')
GROUP BY 1
ORDER BY cnt DESC;
```

**Expected:** Zero rows. Any event_type not in the extraction config would have produced NULL from/to/amount and been filtered out. If rows appear, the extraction config needs updating.

---

## Phase 2b: Seed Gap Check (Stablecoin Contracts)

Compare legacy stablecoin_contracts against nextgen protocol_contracts for this chain. Surfaces missing stablecoin seeds that would cause the enriched view's `token_asset_class` to be NULL.

```sql
-- Check if legacy stablecoin_contracts table exists and compare against nextgen
WITH legacy AS (
    SELECT symbol, contract_address, num_decimals, coingecko_id
    FROM PC_DBT_DB.PROD.FACT_$ARGUMENTS_STABLECOIN_CONTRACTS
),
nextgen AS (
    SELECT token_symbol, contract_address, decimals, protocol_code, asset_class
    FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
    WHERE chain = '$ARGUMENTS' AND is_current = true
)
SELECT l.symbol, l.contract_address, l.num_decimals, l.coingecko_id,
       CASE WHEN n.contract_address IS NOT NULL THEN 'IN BOTH' ELSE 'LEGACY ONLY' END as status,
       n.protocol_code, n.asset_class
FROM legacy l
LEFT JOIN nextgen n ON LOWER(l.contract_address) = LOWER(n.contract_address)
ORDER BY status DESC, l.symbol;
```

If the legacy table does not exist (`Object does not exist`), skip and note in report.

**Any 'LEGACY ONLY' rows** mean stablecoins that downstream enriched views (token_transfers, address_balances) won't classify correctly. Flag as HIGH severity and provide the seed CSV rows to add to `protocol_contracts_seed.csv`.

---

## Phase 3: Pricing Quality

Pricing columns (`amount_usd`, `price_usd`, `token_symbol`) are NOT on the base table —
they're computed at query time by `GOLD.EVM.VW_TOKEN_TRANSFERS_ENRICHED` via join to
`daily_token_prices_by_chain`. All pricing queries in this phase use the enriched view.

### Step 3.1: Pricing Coverage

```sql
SELECT
    COUNT(*) as total,
    COUNT_IF(price_usd > 0) as priced,
    COUNT_IF(price_usd IS NULL) as unpriced,
    ROUND(100.0 * COUNT_IF(price_usd > 0) / COUNT(*), 2) as priced_pct,
    COUNT(DISTINCT token_symbol) as distinct_symbols
FROM GOLD.EVM.VW_TOKEN_TRANSFERS_ENRICHED
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3;
```

**Expected:** Priced percentage should be > 0%. If 0%, mark validation as FAIL — `amount_usd` is the primary analytical column and all-NULL renders the output unusable. Mature chains should be > 70%.

### Step 3.2: Top Tokens by Volume

```sql
SELECT
    token_symbol,
    contract_address,
    COUNT(*) as transfer_count,
    SUM(amount_usd) as total_usd
FROM GOLD.EVM.VW_TOKEN_TRANSFERS_ENRICHED
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3 AND price_usd > 0
GROUP BY 1, 2
ORDER BY total_usd DESC
LIMIT 15;
```

**Expected:** Recognizable tokens (USDT, USDC, WETH, etc.) at the top. USD volumes should look reasonable.

### Step 3.3: Sanity Check Amounts

```sql
SELECT
    MIN(amount_raw) as min_raw,
    MAX(amount_raw) as max_raw,
    AVG(amount_native) as avg_native,
    MAX(amount_usd) as max_usd,
    COUNT_IF(amount_native < 0) as negative_native,
    COUNT_IF(amount_usd < 0) as negative_usd
FROM GOLD.EVM.VW_TOKEN_TRANSFERS_ENRICHED
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3;
```

**Expected:** No negative amounts. Max USD should look reasonable (not astronomical overflow values).

---

## Phase 4: Data Integrity

### Step 4.1: NULL Checks on Critical Columns

```sql
SELECT
    COUNT(*) as total,
    COUNT_IF(transaction_hash IS NULL) as null_tx_hash,
    COUNT_IF(event_index IS NULL) as null_event_idx,
    COUNT_IF(artemis_chain_id IS NULL) as null_chain_id,
    COUNT_IF(block_date IS NULL) as null_block_date,
    COUNT_IF(from_address IS NULL) as null_from,
    COUNT_IF(to_address IS NULL) as null_to,
    COUNT_IF(amount_raw IS NULL) as null_amount_raw,
    COUNT_IF(contract_address IS NULL) as null_contract,
    COUNT_IF(topic_0 IS NULL) as null_topic_0,
    COUNT_IF(source_row_hash IS NULL) as null_src_hash
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3;
```

**Expected:** All NULL counts = 0 (the model filters out NULL amounts in the WHERE clause).

### Step 4.2: Duplicate Check (Full History)

Run on a sized-up warehouse (2XL+) — this scans the chain's full history.
Token_transfers reads from decoded_events — if upstream has dupes, they cascade here.

```sql
USE WAREHOUSE NEXTGEN_EVM_2XL;

-- Global dupe count for the chain
SELECT COUNT(*) as total_dupe_pairs
FROM (
    SELECT transaction_hash, event_index, artemis_chain_id
    FROM GOLD.EVM.TOKEN_TRANSFERS
    WHERE chain = '<chain>'
    GROUP BY 1, 2, 3
    HAVING COUNT(*) > 1
);
```

If dupes are found, get the date distribution:

```sql
WITH dupes AS (
    SELECT block_date, transaction_hash, event_index, artemis_chain_id, COUNT(*) as cnt
    FROM GOLD.EVM.TOKEN_TRANSFERS
    WHERE chain = '<chain>'
    GROUP BY 1, 2, 3, 4
    HAVING COUNT(*) > 1
)
SELECT
    MIN(block_date) as earliest_dupe,
    MAX(block_date) as latest_dupe,
    COUNT(*) as total_dupe_pairs,
    COUNT(DISTINCT block_date) as dates_affected,
    SUM(cnt - 1) as excess_rows
FROM dupes;
```

**Expected:** Zero dupe pairs.

**If dupes found:** Check decoded_events first — dupes cascade downstream. Fix upstream, then re-run token_transfers.

### Step 4.3: Orphan Check (vs decoded_events)

Token transfer rows with no upstream decoded event:

```sql
SELECT COUNT(*) as orphan_rows
FROM GOLD.EVM.TOKEN_TRANSFERS tt
LEFT JOIN GOLD.EVM.DECODED_EVENTS de
    ON tt.transaction_hash = de.transaction_hash
    AND tt.event_index = de.event_index
    AND tt.artemis_chain_id = de.artemis_chain_id
    AND de.block_date = tt.block_date
WHERE tt.chain = '<chain>'
    AND tt.block_date >= CURRENT_DATE - 3
    AND de.transaction_hash IS NULL;
```

**Expected:** Zero.

### Step 4.4: Address Validation

```sql
SELECT
    COUNT_IF(from_address = '0x0000000000000000000000000000000000000000' AND transfer_category != 'mint') as bad_mint_detection,
    COUNT_IF(to_address = '0x0000000000000000000000000000000000000000' AND transfer_category != 'burn') as bad_burn_detection,
    COUNT_IF(LENGTH(from_address) != 42) as bad_from_length,
    COUNT_IF(LENGTH(to_address) != 42) as bad_to_length
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3;
```

**Expected:** All counts = 0.

---

## Phase 5: Metadata & Pipeline Health

### Step 5.1: Check Recency Watermark

```sql
SELECT chain, synced_through_ts, last_synced_at
FROM CORE.REGISTRY.METADATA_RECENCY
WHERE dimension_name = 'events_metadata'
  AND consumer_model = 'token_transfers'
  AND chain = '<chain>';
```

**Expected:** `synced_through_ts` should be recent. `last_synced_at` should match the model run time.

### Step 5.2: Watermark vs Freshness Divergence

Compare the watermark (detection system is current) against actual data freshness across the full pipeline (fact_events → decoded_events → token_transfers):

<!-- TODO: The CROSS JOIN subqueries do full-table MAX(block_date) scans filtered only by chain.
     On large chains (ethereum, arbitrum) these are expensive. Adding block_date >= CURRENT_DATE - 30
     would be much cheaper and still diagnostic. Keeping full scans for now for correctness
     (a chain with only old data would show wrong max_date with a window filter). -->

```sql
SELECT
    mr.chain,
    mr.synced_through_ts as watermark,
    mr.last_synced_at as last_synced,
    fe.max_date as fact_events_max_date,
    de.max_date as decoded_events_max_date,
    tt.max_date as token_transfers_max_date,
    DATEDIFF(day, tt.max_date, CURRENT_DATE) as days_stale,
    CASE
        WHEN DATEDIFF(day, fe.max_date, CURRENT_DATE) > 3
        THEN 'UPSTREAM STALE — fact_events behind, not a token_transfers problem'
        WHEN DATEDIFF(day, de.max_date, CURRENT_DATE) > 3
        THEN 'DECODED_EVENTS STALE — fix decoded_events first, then token_transfers will follow'
        WHEN DATEDIFF(day, tt.max_date, CURRENT_DATE) > 3
             AND mr.last_synced_at > DATEADD(day, -2, CURRENT_TIMESTAMP())
        THEN 'DIVERGENT — watermark advancing but token_transfers data not flowing'
        WHEN DATEDIFF(day, tt.max_date, CURRENT_DATE) > 3
        THEN 'STALE — pipeline not running'
        ELSE 'OK'
    END as health_status
FROM CORE.REGISTRY.METADATA_RECENCY mr
CROSS JOIN (
    SELECT MAX(block_date) as max_date
    FROM GOLD.EVM.FACT_EVENTS
    WHERE chain = '<chain>'
) fe
CROSS JOIN (
    SELECT MAX(block_date) as max_date
    FROM GOLD.EVM.DECODED_EVENTS
    WHERE chain = '<chain>'
) de
CROSS JOIN (
    SELECT MAX(block_date) as max_date
    FROM GOLD.EVM.TOKEN_TRANSFERS
    WHERE chain = '<chain>'
) tt
WHERE mr.dimension_name = 'events_metadata'
  AND mr.consumer_model = 'token_transfers'
  AND mr.chain = '<chain>';
```

**Expected:** `health_status = 'OK'`. The CASE evaluates upstream-first so the diagnosis points to the actual bottleneck:
- UPSTREAM STALE → ingestion issue (Goldsky/Flipside/Dune)
- DECODED_EVENTS STALE → fix decoded_events pipeline first
- DIVERGENT → token_transfers model runs but produces no rows — investigate event_category join, CTE filter window
- STALE → pipeline not running for this chain

### Step 5.3: has_event_data Distribution

Check the `has_event_data` distribution. This flag indicates whether the raw event `data` field has a non-empty payload (`data IS NOT NULL AND data != '0x'`). Some chains (e.g., tron) use 100% pre-decoded overrides where `data = '0x'` on all rows — these still have valid `decoded_log` from the override path.

```sql
SELECT
    has_event_data,
    COUNT(*) as cnt,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.DECODED_EVENTS
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3
GROUP BY 1;
```

**Expected:** Informational only — `has_event_data` is not used as a filter in token_transfers. Note the distribution for diagnostic context (e.g., 100% FALSE indicates an override-path chain).

---

## Phase 6: Root Cause Diagnosis

**This phase runs ONLY when earlier phases detected issues.** For each issue found, trace the root cause using the decision trees below. Skip this phase entirely if all prior phases passed.

### 6.1: Stale Data (max_date behind by >3 days)

When Step 1.1 shows token_transfers max_date is significantly behind:

```sql
-- Is decoded_events also stale, or just token_transfers?
SELECT
    'decoded_events' as table_name,
    MAX(block_date) as max_date
FROM GOLD.EVM.DECODED_EVENTS WHERE chain = '<chain>'
UNION ALL
SELECT 'fact_events', MAX(block_date)
FROM GOLD.EVM.FACT_EVENTS WHERE chain = '<chain>'
UNION ALL
SELECT 'token_transfers', MAX(block_date)
FROM GOLD.EVM.TOKEN_TRANSFERS WHERE chain = '<chain>';
```

**Decision tree:**
- If fact_events is stale → upstream ingestion issue (Goldsky/Flipside/Dune). Not a token_transfers problem.
- If decoded_events is stale but fact_events is current → decoded_events pipeline issue. Fix upstream first.
- If decoded_events is current but token_transfers is stale → token_transfers pipeline issue. Check:
  1. Step 5.2 (watermark divergence) — is the model running but producing nothing?
  2. Step 5.3 (has_event_data) — is the filter blocking all rows?
  3. Does the CTE filter lookback window cover the gap? Try `lookback_days` override.

### 6.2: Orphan Rows (token_transfers rows with no upstream decoded_events)

When Step 4.3 finds orphans:

```sql
-- Which dates have orphans, and does decoded_events have data on those dates?
WITH orphan_dates AS (
    SELECT tt.block_date, COUNT(*) as orphan_count
    FROM GOLD.EVM.TOKEN_TRANSFERS tt
    LEFT JOIN GOLD.EVM.DECODED_EVENTS de
        ON tt.transaction_hash = de.transaction_hash
        AND tt.event_index = de.event_index
        AND tt.artemis_chain_id = de.artemis_chain_id
        AND de.block_date = tt.block_date
    WHERE tt.chain = '<chain>'
        AND tt.block_date >= CURRENT_DATE - 30
        AND de.transaction_hash IS NULL
    GROUP BY tt.block_date
)
SELECT
    od.block_date,
    od.orphan_count,
    COALESCE(de.de_count, 0) as decoded_events_rows,
    CASE
        WHEN COALESCE(de.de_count, 0) = 0 THEN 'UPSTREAM WIPE — decoded_events empty on this date'
        WHEN COALESCE(de.de_count, 0) < od.orphan_count THEN 'PARTIAL UPSTREAM LOSS — decoded_events has fewer rows'
        ELSE 'RECLASSIFICATION — upstream exists but orphans remain (check dim changes)'
    END as root_cause
FROM orphan_dates od
LEFT JOIN (
    SELECT block_date, COUNT(*) as de_count
    FROM GOLD.EVM.DECODED_EVENTS
    WHERE chain = '<chain>'
    GROUP BY block_date
) de ON od.block_date = de.block_date
ORDER BY od.block_date;
```

**Decision tree:**
- UPSTREAM WIPE → decoded_events was re-processed and skipped this date. Fix: backfill decoded_events first, then re-run token_transfers with `fully_backfill_chains`.
- PARTIAL UPSTREAM LOSS → decoded_events lost some rows. Same fix as above.
- RECLASSIFICATION → dim changed, orphan cleanup post-hook should handle this. If it didn't, check watermark timing.

### 6.3: Extraction Gap (upstream has data, token_transfers doesn't)

When Step 1.2 shows upstream_rows >> transfer_rows for specific dates:

```sql
-- Check if the gap dates fall outside the detection/lookback window
SELECT
    de.block_date,
    de.upstream_rows,
    COALESCE(tt.transfer_rows, 0) as transfer_rows,
    de.upstream_rows - COALESCE(tt.transfer_rows, 0) as gap_rows,
    CASE
        WHEN de.block_date >= CURRENT_DATE - 3 THEN 'WITHIN lookback window — should have been picked up'
        ELSE 'OUTSIDE lookback window — needs fully_backfill_chains or lookback_days override'
    END as window_status
FROM (
    SELECT de.block_date, COUNT(*) as upstream_rows
    FROM GOLD.EVM.DECODED_EVENTS de
    INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
        ON de.topic_0 = ed.topic_zero
        AND de.indexed_topic_count = ed.indexed_topic_count
        AND ed.is_current = TRUE
    WHERE de.chain = '<chain>'
        AND ed.event_category = 'token_transfer'
        AND de.block_date >= CURRENT_DATE - 30
    GROUP BY de.block_date
) de
LEFT JOIN (
    SELECT block_date, COUNT(*) as transfer_rows
    FROM GOLD.EVM.TOKEN_TRANSFERS
    WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 30
    GROUP BY block_date
) tt ON de.block_date = tt.block_date
WHERE COALESCE(tt.transfer_rows, 0) < de.upstream_rows * 0.5
ORDER BY de.block_date;
```

**Decision tree:**
- WITHIN lookback window → model ran but failed to extract. Check has_event_data filter, event_category join, extraction config.
- OUTSIDE lookback window → normal incremental wouldn't cover this date. Fix: `fully_backfill_chains: ["<chain>"]` or `lookback_days: N`.

### 6.4: Spurious Rows (wrong topic_0s in token_transfers)

When row counts seem inflated or event_type distribution looks wrong:

```sql
-- Check topic_0 distribution in token_transfers vs dim classification
SELECT
    tt.topic_0,
    ed.event_name,
    ed.event_category,
    COUNT(*) as tt_rows,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.TOKEN_TRANSFERS tt
LEFT JOIN GOLD.EVENTS_METADATA.EVENTS ed
    ON tt.topic_0 = ed.topic_zero
    AND ed.indexed_topic_count = 2  -- most common ERC-20
    AND ed.is_current = TRUE
WHERE tt.chain = '<chain>'
    AND tt.block_date >= CURRENT_DATE - 7
GROUP BY 1, 2, 3
ORDER BY tt_rows DESC
LIMIT 20;
```

**Expected:** All topic_0s should have `event_category = 'token_transfer'`. If non-token-transfer events appear (approval, swap, deposit, sync), the chain has spurious historical rows from a backfill before the event_category filter was in place.

**If spurious rows found:** Check if the issue is historical-only or ongoing:

```sql
-- Are recent rows (last 3 days) clean?
SELECT
    ed.event_category,
    COUNT(*) as cnt
FROM GOLD.EVM.TOKEN_TRANSFERS tt
INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
    ON tt.topic_0 = ed.topic_zero
    AND ed.indexed_topic_count = 2
    AND ed.is_current = TRUE
WHERE tt.chain = '<chain>'
    AND tt.block_date >= CURRENT_DATE - 3
    AND ed.event_category != 'token_transfer'
GROUP BY 1;
```

- If recent data is clean → historical backfill issue. Fix: `fully_backfill_chains: ["<chain>"]` to replace all partitions.
- If recent data also has spurious rows → active pipeline issue. Investigate CTE filter and dim join.

### 6.5: Duplicates (>1 row per unique key)

When Step 4.2 finds duplicates:

**First check:** Are there dupes in decoded_events for this chain? Token_transfers reads
from decoded_events — upstream dupes cascade downstream. Always fix upstream first.

```sql
SELECT COUNT(*) as upstream_dupe_pairs
FROM (
    SELECT transaction_hash, event_index, artemis_chain_id
    FROM GOLD.EVM.DECODED_EVENTS
    WHERE chain = '<chain>'
    GROUP BY 1, 2, 3
    HAVING COUNT(*) > 1
);
```

**If upstream is clean but token_transfers has dupes — choose approach based on chain size:**

**Option A: Targeted dedup (RECOMMENDED for chains with >5B rows):**

```sql
USE WAREHOUSE NEXTGEN_EVM_2XL;

-- Step 1: Find just the duplicate keys
CREATE OR REPLACE TEMPORARY TABLE _<chain>_tt_dupe_keys AS
SELECT transaction_hash, event_index, artemis_chain_id
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>'
GROUP BY 1, 2, 3
HAVING COUNT(*) > 1;

-- Step 2: Save deduplicated versions of ONLY the duped rows
CREATE OR REPLACE TEMPORARY TABLE _<chain>_tt_dupe_fixes AS
SELECT d.*
FROM GOLD.EVM.TOKEN_TRANSFERS d
INNER JOIN _<chain>_tt_dupe_keys k
    ON d.transaction_hash = k.transaction_hash
    AND d.event_index = k.event_index
    AND d.artemis_chain_id = k.artemis_chain_id
WHERE d.chain = '<chain>'
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY d.transaction_hash, d.event_index, d.artemis_chain_id
    ORDER BY d.ingested_at DESC
) = 1;

-- Step 3: Delete ONLY the duped rows (both copies)
DELETE FROM GOLD.EVM.TOKEN_TRANSFERS d
USING _<chain>_tt_dupe_keys k
WHERE d.transaction_hash = k.transaction_hash
  AND d.event_index = k.event_index
  AND d.artemis_chain_id = k.artemis_chain_id
  AND d.chain = '<chain>';

-- Step 4: Insert back the clean single copies
INSERT INTO GOLD.EVM.TOKEN_TRANSFERS SELECT * FROM _<chain>_tt_dupe_fixes;

-- Step 5: Verify
SELECT COUNT(*) as remaining_dupe_pairs
FROM (
    SELECT transaction_hash, event_index, artemis_chain_id
    FROM GOLD.EVM.TOKEN_TRANSFERS
    WHERE chain = '<chain>'
    GROUP BY 1, 2, 3
    HAVING COUNT(*) > 1
);
```

**Option B: Full-table CTAS (OK for chains with <5B rows):**

```sql
USE WAREHOUSE NEXTGEN_EVM_2XL;

CREATE OR REPLACE TEMPORARY TABLE _<chain>_tt_deduped AS
SELECT *
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>'
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY transaction_hash, event_index, artemis_chain_id
    ORDER BY ingested_at DESC
) = 1;

DELETE FROM GOLD.EVM.TOKEN_TRANSFERS WHERE chain = '<chain>';

INSERT INTO GOLD.EVM.TOKEN_TRANSFERS SELECT * FROM _<chain>_tt_deduped;

-- Step 4: Verify
SELECT COUNT(*) as remaining_dupe_pairs
FROM (
    SELECT transaction_hash, event_index, artemis_chain_id
    FROM GOLD.EVM.TOKEN_TRANSFERS
    WHERE chain = '<chain>'
    GROUP BY 1, 2, 3
    HAVING COUNT(*) > 1
);
```

**IMPORTANT:** All steps must run in the same session — temp tables are session-scoped.
If your session drops between steps, the temp table is lost. Snowflake UI can show
"Something went wrong" on long-running queries while the query continues server-side —
check Query History to confirm status before re-running.

**Timing expectations (on 2XL/3XL):**
- Option A (targeted): Minutes regardless of chain size (only touches duped rows)
- Option B CTAS: ~3 min per 1B rows. Chains >20B rows can take 1+ hours.

**Concurrency:** Snowflake MVCC allows dedup on multiple chains in parallel worksheets safely.

**Decision tree:**
- Upstream (decoded_events) has dupes → fix there first (see decoded_events validation skill 6.5), then re-run token_transfers.
- Upstream clean, token_transfers has dupes → dedup token_transfers directly, then re-run to verify.

### 6.6: Pricing Anomalies

When Step 3.3 shows extreme max_usd values:

```sql
-- Identify the specific token causing the anomaly
SELECT
    contract_address,
    token_symbol,
    decimals,
    price_usd,
    MAX(amount_usd) as max_usd,
    COUNT(*) as transfer_count
FROM GOLD.EVM.VW_TOKEN_TRANSFERS_ENRICHED
WHERE chain = '<chain>'
    AND block_date >= CURRENT_DATE - 7
    AND amount_usd > 1e9  -- > $1B per transfer
GROUP BY 1, 2, 3, 4
ORDER BY max_usd DESC
LIMIT 10;
```

**Decision tree:**
- Wrong decimals (e.g., 18 instead of 8) → inflated amount_native. Check `coingecko_token_corrections_seed.csv` for an override or investigate the CoinGecko source.
- Low-liquidity token with unreliable price → cosmetic issue. Consider adding to a pricing exclusion list (no existing mechanism — flag as enhancement).
- Correct decimals, correct price, genuinely large transfer → not a bug.

---

## Phase 7: Triage Summary

**Generate this section ONLY when Phase 6 identified issues.** For each issue, produce a triage entry:

```markdown
### Issue: <one-line description>

| Field | Value |
|-------|-------|
| **Severity** | CRITICAL / HIGH / LOW |
| **Chain** | <chain> |
| **Root Cause** | <diagnosis from Phase 6> |
| **Impact** | <what downstream consumers see> |
| **Fix Type** | Code change / Operational (dbt run) / Seed update / Manual SQL |
| **Fix Command** | `<exact command or code change needed>` |
| **Verification** | `<query to confirm the fix worked>` |
```

**Severity guide:**
- **CRITICAL:** Data is actively wrong for downstream consumers (spurious rows, wrong pricing affecting aggregates)
- **HIGH:** Data is stale or incomplete (gaps, stale max_date, orphans visible in base table)
- **LOW:** Cosmetic issues invisible to view-based consumers (duplicates deduped by views, base-table-only artifacts)

---

## Phase 8: Legacy Comparison Tests (Previously Phase 6)

Run existing `compare_to_legacy` dbt tests to validate the chain against legacy. Tests are already configured for all 23 chains with legacy token_transfers tables. Run via tag selectors.

**Tag structure:**
- `legacy_comparison_core` — all token_transfers + decoded_events tests
- `legacy_comparison_stablecoins` — all stablecoin transfer + volume tests
- Chain names are standalone tags (e.g., `ethereum`, `arbitrum`)

**Known difference:** `amount_native` is NOT compared in token_transfers tests (except tempo). Nextgen and legacy use different decimal sources (CoinGecko contract metadata vs Flipside), causing systematic mismatches even when `amount_raw` matches perfectly. The on-chain truth (`amount_raw`) is the correct comparison point.

### Step 8.1: Run Existing Tests

Tests are pre-configured for all chains with legacy tables. Run them:

```bash
# Token transfers comparison for this chain
dbt test -s "tag:legacy_comparison_core,tag:<chain>" \
  --vars '{"run_legacy_comparison": true}' --target prod

# Stablecoin comparison (if chain has legacy stablecoin tables)
dbt test -s "tag:legacy_comparison_stablecoins,tag:<chain>" \
  --vars '{"run_legacy_comparison": true}' --target prod

# Or run everything for this chain at once
dbt test -s "tag:legacy_comparison,tag:<chain>" \
  --vars '{"run_legacy_comparison": true}' --target prod
```

**Chains with no legacy tables (skip this phase):** soneium, story, gnosis, worldchain, zksync.
**Chains with token_transfers only (no stablecoin tests):** abstract, berachain, codex, ink, plume, unichain.
**Tron stablecoins excluded:** Base58 addresses need hex conversion investigation.

### Step 8.2: Interpret Results

**PASS** — row-level data matches on overlapping rows within tolerance.

**FAIL with `amount_native` mismatches** — this is a known decimal source difference (nextgen uses CoinGecko contract metadata, legacy uses Flipside). If only `amount_native` mismatches and `amount_raw` matches, this is expected and not a data quality issue. The token_transfers tests intentionally exclude `amount_native` for this reason (except tempo where sources agree).

**FAIL with `amount_raw` mismatches** — this indicates a real extraction difference. Investigate using the debug SQL queries in the test output.

**FAIL with `contract_address`/`from_address`/`to_address` mismatches** — check for case sensitivity issues (nextgen lowercases all addresses).

**ERROR** — typically Snowflake auth timeout on long-running tests. Re-authenticate (`snow sql -c artemis -q "SELECT 1"`) and rerun.

**Row count differences (NEW > LEGACY)** — expected. Nextgen keeps NULL/negative amounts for observability while legacy filters them out. The test only compares overlapping rows (inner join on transaction_hash + event_index), so extra nextgen rows don't cause failures.

### Step 8.3: Adding Tests for New Chains

If a chain doesn't have tests yet, add them following this pattern.

**Register source** in `nextgen_dbt/models/legacy_sources.yml`:

```yaml
      - name: fact_<chain>_token_transfers
        description: "Legacy <Chain> token transfers table"
```

**Add test** in `nextgen_dbt/models/core/evm/schema.yml` under `vw_evm_token_transfers_enriched.tests`:

```yaml
      - compare_to_legacy:
          tags: ['legacy_comparison', 'legacy_comparison_core', '<chain>']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
            snowflake_warehouse: ANALYTICS_XL
          chain_filter: <chain>
          legacy_table: fact_<chain>_token_transfers
          unique_key: [transaction_hash, event_index]
          include_columns:
            - transaction_hash
            - event_index
            - contract_address
            - from_address
            - to_address
            - amount_raw
            - block_timestamp
          numeric_columns: [amount_raw]
          numeric_tolerance: 1e-6
          timestamp_columns: [block_timestamp]
```

**Key decisions:**
- **Do NOT include `amount_native`** — decimal sources differ systematically between nextgen and legacy, causing false failures on every non-trivial chain.
- **Do NOT include `aggregate_columns`** — nextgen keeps NULL/negative amounts that legacy filters out, causing aggregate sum mismatches.
- **`numeric_tolerance: 1e-6`** — allows FLOAT vs NUMBER precision drift while catching material issues (wrong decimals = 10x+ difference).
- **Tags**: Use `legacy_comparison_core` (not `legacy_comparison_<chain>`). Add the chain name as a standalone tag for intersection selectors.

### Step 8.5: Add Stablecoin Subset Comparison Test (if applicable)

If the chain has a legacy stablecoin_transfers table, add a filtered comparison. This catches stablecoin-specific regressions that might be masked in the full token transfers comparison.

First, identify the stablecoin contract addresses for this chain:

```sql
SELECT DISTINCT contract_address, COUNT(*) as cnt
FROM PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_TRANSFERS
WHERE date >= CURRENT_DATE - 3
GROUP BY 1
ORDER BY cnt DESC;
```

Then add the test:

```yaml
      # <Chain>: compare nextgen token transfers (stablecoin subset) vs legacy stablecoin transfers
      - compare_to_legacy:
          tags: ['legacy_comparison', 'legacy_comparison_stablecoins', '<chain>']
          config:
            enabled: "{{ var('run_legacy_comparison', false) }}"
            snowflake_warehouse: ANALYTICS_XL
          chain_filter: <chain>
          legacy_table: fact_<chain>_stablecoin_transfers
          unique_key: [transaction_hash, event_index]
          column_mappings:          # ← adjust based on Step 6.2 output
            transaction_hash: tx_hash
            event_index: index
            amount_native: amount
          extra_where: >-
            contract_address IN (
              '<address_1>',
              '<address_2>'
            )
          include_columns:
            - transaction_hash
            - event_index
            - from_address
            - to_address
            - amount_native
            - block_timestamp
          numeric_columns: [amount_native]
          timestamp_columns: [block_timestamp]
```

**Notes:**
- `extra_where`: Filters the nextgen side to only stablecoin contracts. Get addresses from the legacy table (Step 6.5 query above).
- `column_mappings`: Legacy stablecoin tables often have different column names than legacy token_transfers tables. Check both schemas.

### Step 8.6: Add Aggregate Volume Comparison Test (if applicable)

If the chain has a legacy `stablecoin_metrics_all` table, add a standalone aggregate test.
This compares daily USD volume and transaction counts — catches pricing or filtering divergence.

Create a new test file at `nextgen_dbt/tests/core/evm/compare_<chain>_stablecoin_volume.sql`:

```sql
{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_stablecoins', '<chain>'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='ANALYTICS_XL',
        severity='warn'
    )
}}

{% set stablecoin_contracts = [
    '<address_1>',
    '<address_2>'
] %}

with nextgen_daily as (
    select
        block_date,
        contract_address,
        sum(amount_usd) as total_volume_usd,
        count(*) as total_txn_count
    from {{ ref('vw_evm_token_transfers_enriched') }}
    where chain = '<chain>'
      and contract_address in ({{ "'" ~ stablecoin_contracts | join("', '") ~ "'" }})
      and transfer_category = 'transfer'
      and block_date >= dateadd(day, -3, current_date())
    group by 1, 2
),

legacy_daily as (
    select
        date as block_date,
        contract_address,
        sum(stablecoin_transfer_volume) as total_volume_usd,
        sum(stablecoin_daily_txns) as total_txn_count
    from {{ source('LEGACY_PROD', 'fact_<chain>_stablecoin_metrics_all') }}
    where date >= dateadd(day, -3, current_date())
    group by 1, 2
),

comparison as (
    select
        coalesce(n.block_date, l.block_date) as block_date,
        coalesce(n.contract_address, l.contract_address) as contract_address,
        coalesce(n.total_volume_usd, 0) as nextgen_volume,
        coalesce(l.total_volume_usd, 0) as legacy_volume,
        coalesce(n.total_txn_count, 0) as nextgen_txns,
        coalesce(l.total_txn_count, 0) as legacy_txns,
        abs(coalesce(n.total_volume_usd, 0) - coalesce(l.total_volume_usd, 0)) as volume_diff,
        abs(coalesce(n.total_txn_count, 0) - coalesce(l.total_txn_count, 0)) as txn_diff
    from nextgen_daily n
    full outer join legacy_daily l
        on n.block_date = l.block_date
        and n.contract_address = l.contract_address
)

select *
from comparison
where volume_diff > 0.01
   or txn_diff > 0
order by block_date, contract_address
```

**Notes:**
- Uses `vw_evm_token_transfers_enriched` (not base table) because `amount_usd` is computed in the view.
- `transfer_category = 'transfer'` excludes mints/burns to match legacy `stablecoin_transfer_volume` semantics.
- Tolerance: 0.01 USD for volume (pricing source differences), 0 for transaction count (must match exactly).
- Also register `fact_<chain>_stablecoin_metrics_all` in `legacy_sources.yml`.

### Step 8.7: Run and Verify

```bash
# Run token_transfers comparison for this chain
dbt test -s "tag:legacy_comparison_core,tag:<chain>" \
  --vars '{"run_legacy_comparison": true}' --target prod

# Run stablecoin comparison (if applicable)
dbt test -s "tag:legacy_comparison_stablecoins,tag:<chain>" \
  --vars '{"run_legacy_comparison": true}' --target prod
```

**Expected:** All tests pass. If row-level mismatches occur, the test output includes debug SQL queries — run them in Snowflake to investigate.

**Common failure causes:**
- `amount_native` mismatches — **expected**, do NOT include in token_transfers tests (decimal source difference)
- Column mapping wrong (legacy uses different column name)
- Extra WHERE filter missing stablecoin contracts
- Legacy table has different date range than nextgen (lookback window mismatch)
- Numeric precision differences (float vs number) — use `numeric_tolerance: 1e-6`
- Snowflake auth timeout on large chains — re-authenticate and rerun

---

## Validation Report

Save to: `nextgen_dbt/documentation/migration_validation_reports/token_transfers/<chain>_token_transfers_validation.md`

```markdown
# Token Transfers Validation: <CHAIN>

**Date:** YYYY-MM-DD
**Status:** PASS / FAIL

## Coverage
- Date range: <min> to <max> (<N> days)
- Total rows: <N> transfers / <N> upstream token_transfer events
- Extraction filter rate: <pct>% filtered (zero/null amounts)
- Date gaps: None / <list>

## Extraction Quality
- Transfer categories: transfer <pct>%, mint <pct>%, burn <pct>%
- Event types: erc20_transfer <pct>%, nonstandard_mint <pct>%, nonstandard_burn <pct>%
- Transfer classifications: <distribution>

## Pricing
- Priced: <pct>% (<N> priced / <N> total)
- Distinct symbols: <N> (<N> UNMAPPED)
- Top tokens: <list>

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Pipeline Health
- Recency watermark: <timestamp>
- Last synced: <timestamp>
- Watermark vs freshness: OK / DIVERGENT / STALE
- has_event_data coverage: <pct>% TRUE (if <100%, note override-path chain)

## Triage (if issues found)

For each issue, include:

| Field | Value |
|-------|-------|
| **Severity** | CRITICAL / HIGH / LOW |
| **Root Cause** | <one-line diagnosis from Phase 6> |
| **Impact** | <what downstream consumers see> |
| **Fix Type** | Code change / Operational (dbt run) / Seed update / Manual SQL |
| **Fix Command** | `<exact command or code change needed>` |
| **Verification** | `<query to confirm the fix worked>` |

## Legacy Comparison
- Legacy token_transfers table: exists / not found
- Legacy stablecoin_transfers table: exists / not found
- compare_to_legacy tests: configured in schema.yml / skipped (no legacy table)
- Aggregate volume test: configured / skipped (no legacy metrics table)
- Test results: PASS / FAIL / not run
```

### Updating Existing Reports

Before writing the report, check if a validation report already exists at the target path. If one exists:

1. **Read the existing report** to understand previous validation state (row counts, NULL rates, issues found, status)
2. **Add a "Revision History" section** at the top of the report tracking each validation run:
   ```markdown
   ## Revision History
   | Date | Status | Notes |
   |------|--------|-------|
   | YYYY-MM-DD | PASS | Re-validated after extraction config change (targeted classification) |
   | YYYY-MM-DD | PASS | Initial validation |
   ```
3. **Compare key metrics** between the previous and current run:
   - Row count delta (increase/decrease and why)
   - NULL amount_raw rate change (e.g., "Redeem NULL rate: 100% → 0% after extraction fix")
   - New event_types appearing (e.g., `tether_nonstandard_mint` replacing `nonstandard_mint`)
   - Coverage changes in pricing
4. **Update all sections** with current data — do not append, replace the metrics with fresh numbers
5. **Note what changed** in a "Changes Since Last Validation" section if the re-run was triggered by a pipeline or config change
