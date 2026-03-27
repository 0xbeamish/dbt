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

## Phase 6: Legacy Comparison Tests

Configure `compare_to_legacy` dbt tests so the chain's token transfers can be continuously validated against the legacy pipeline. These tests run via `dbt test --vars '{"run_legacy_comparison": true}'` and catch regressions.

### Step 6.1: Check for Legacy Tables

First, verify what legacy tables exist for this chain:

```sql
SELECT table_name
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD'
  AND (
    table_name ILIKE 'FACT_<CHAIN>_TOKEN_TRANSFERS'
    OR table_name ILIKE 'FACT_<CHAIN>_STABLECOIN_TRANSFERS'
    OR table_name ILIKE 'FACT_<CHAIN>_STABLECOIN_METRICS%'
  )
ORDER BY table_name;
```

If no legacy tables exist, skip this phase — legacy comparison is only possible for chains that have been through the legacy pipeline.

### Step 6.2: Inspect Legacy Schema

For each legacy table found, check column names to determine what `column_mappings` are needed:

```sql
SELECT column_name, data_type
FROM PC_DBT_DB.INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'PROD'
  AND table_name = 'FACT_<CHAIN>_TOKEN_TRANSFERS'
ORDER BY ordinal_position
LIMIT 30;
```

**Common column name differences (nextgen → legacy):**

| Nextgen column | Common legacy variants |
|----------------|----------------------|
| `transaction_hash` | `tx_hash`, `transaction_hash` |
| `event_index` | `index`, `log_index`, `event_index` |
| `amount_native` | `amount`, `amount_native` |
| `from_address` | `from_address`, `sender` |
| `to_address` | `to_address`, `receiver` |

Only add `column_mappings` for columns where names actually differ. If a column has the same name in both tables, no mapping is needed.

### Step 6.3: Register Legacy Source

Add legacy table entries to `nextgen_dbt/models/legacy_sources.yml` under the `LEGACY_PROD` source:

```yaml
      - name: fact_<chain>_token_transfers
        description: "Legacy <Chain> token transfers table"
      - name: fact_<chain>_stablecoin_transfers
        description: "Legacy <Chain> stablecoin transfers table"
```

### Step 6.4: Add Token Transfers Comparison Test

Add to `nextgen_dbt/models/core/evm/schema.yml` under `fact_evm_token_transfers` → `tests:`:

```yaml
      # <Chain>: compare nextgen token transfers vs legacy
      - compare_to_legacy:
          tags: ['legacy_comparison', 'legacy_comparison_<chain>']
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
            - amount_native
            - block_timestamp
          # column_mappings:          ← ONLY if legacy uses different column names
          #   transaction_hash: tx_hash
          #   event_index: index
          numeric_columns: [amount_raw, amount_native]
          aggregate_columns: [amount_native]
          timestamp_columns: [block_timestamp]
```

**Key decisions:**
- `include_columns`: Only compare columns that exist in BOTH tables. Do NOT include `amount_usd`/`price_usd`/`token_symbol` — pricing sources may differ between pipelines and produce false positives.
- `aggregate_columns: [amount_native]`: Catches systematic extraction differences via daily SUM comparison.
- `numeric_columns`: Ensures numeric comparison (not varchar cast) for amounts.
- `column_mappings`: Only needed when legacy uses different column names. Check Step 6.2 output.

### Step 6.5: Add Stablecoin Subset Comparison Test (if applicable)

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
          tags: ['legacy_comparison', 'legacy_comparison_<chain>']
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

### Step 6.6: Add Aggregate Volume Comparison Test (if applicable)

If the chain has a legacy `stablecoin_metrics_all` table, add a standalone aggregate test.
This compares daily USD volume and transaction counts — catches pricing or filtering divergence.

Create a new test file at `nextgen_dbt/tests/core/evm/compare_<chain>_stablecoin_volume.sql`:

```sql
{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_<chain>'],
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

### Step 6.7: Run and Verify

```bash
# Compile to check for syntax errors
dbt compile -s "tag:legacy_comparison_<chain>" --vars '{"run_legacy_comparison": true}'

# Run the tests
dbt test -s "tag:legacy_comparison_<chain>" --vars '{"run_legacy_comparison": true}'
```

**Expected:** All tests pass. If row-level mismatches occur, the test output includes debug SQL queries — run them in Snowflake to investigate.

**Common failure causes:**
- Column mapping wrong (legacy uses different column name)
- Extra WHERE filter missing stablecoin contracts
- Legacy table has different date range than nextgen (lookback window mismatch)
- Numeric precision differences (float vs number) — check if `numeric_columns` is set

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
