# Validate Token Transfers for Chain

Validates `fact_evm_token_transfers` output for a specific chain after onboarding or full refresh. Run this after enabling a chain in `token_transfers_enabled_chains()` and running the model.

**Prerequisite:** The chain must already be validated in decoded_events (`/validate-decoded-events-for-chain`).

**Argument:** `$ARGUMENTS` (chain name, e.g., `tempo`, `ethereum`)

---

## Setup

```bash
cd ~/dbt/nextgen_dbt
```

**SQL execution:** Use `snowsql -c artemis` for all queries.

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
    AND de.has_event_data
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
        AND de.has_event_data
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

```sql
SELECT
    event_type,
    event_name,
    COUNT(*) as cnt,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3
GROUP BY 1, 2
ORDER BY cnt DESC
LIMIT 10;
```

**Expected:** `erc20_transfer` / `Transfer` should dominate. Other types (nonstandard_mint, nonstandard_burn) present if the chain has them.

### Step 2.3: Transfer Classification Distribution

```sql
SELECT
    transfer_classification,
    COUNT(*) as cnt,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER(), 2) as pct
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3
GROUP BY 1
ORDER BY cnt DESC;
```

**Expected:** `transfer` dominates. `mint`, `burn`, `reserve_release`, `reserve_deposit`, `bridge_inflow`, `bridge_outflow` present based on chain activity.

### Step 2.4: Dim Rejoin Verification

Verify token_transfers' event_name/event_type align with the current dim classification:

```sql
SELECT
    tt.topic_0,
    tt.event_name as tt_event_name,
    tt.event_type as tt_event_type,
    ed.event_name as dim_event_name,
    ed.event_type as dim_event_type,
    ed.event_category as dim_event_category,
    COUNT(*) as row_count
FROM GOLD.EVM.TOKEN_TRANSFERS tt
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

Verify all event_types in the data have extraction rules:

```sql
SELECT
    event_type,
    COUNT(*) as cnt
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>'
    AND block_date >= CURRENT_DATE - 3
    AND event_type NOT IN ('erc20_transfer', 'nonstandard_mint', 'nonstandard_burn')
GROUP BY 1
ORDER BY cnt DESC;
```

**Expected:** Zero rows. Any event_type not in the extraction config would have produced NULL from/to/amount and been filtered out. If rows appear, the extraction config needs updating.

---

## Phase 3: Pricing Quality

### Step 3.1: Pricing Coverage

```sql
SELECT
    COUNT(*) as total,
    COUNT_IF(price_usd > 0) as priced,
    COUNT_IF(price_usd = 0) as unpriced,
    ROUND(100.0 * COUNT_IF(price_usd > 0) / COUNT(*), 2) as priced_pct,
    COUNT(DISTINCT token_symbol) as distinct_symbols,
    COUNT_IF(token_symbol = 'UNMAPPED') as unmapped_symbols
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 3;
```

**Expected:** Priced percentage should be > 0%. If 0%, mark validation as FAIL — `amount_usd` is the primary analytical column and all-zero renders the output unusable. Mature chains should be > 70%. UNMAPPED count should be investigated if high.

### Step 3.2: Top Tokens by Volume

```sql
SELECT
    token_symbol,
    contract_address,
    COUNT(*) as transfer_count,
    SUM(amount_usd) as total_usd
FROM GOLD.EVM.TOKEN_TRANSFERS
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
FROM GOLD.EVM.TOKEN_TRANSFERS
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

### Step 4.2: Duplicate Check

```sql
SELECT
    transaction_hash, event_index, artemis_chain_id, COUNT(*) as dupes
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 7
GROUP BY 1, 2, 3
HAVING COUNT(*) > 1
LIMIT 10;
```

**Expected:** Zero rows.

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

## Phase 5: Metadata Recency

### Step 5.1: Check Recency Watermark

```sql
SELECT chain, synced_through_ts, last_synced_at
FROM CORE.REGISTRY.METADATA_RECENCY
WHERE dimension_name = 'events_metadata'
  AND consumer_model = 'token_transfers'
  AND chain = '<chain>';
```

**Expected:** `synced_through_ts` should be recent. `last_synced_at` should match the model run time.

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

## Metadata
- Recency watermark: <timestamp>
- Last synced: <timestamp>
```
