---
name: validate-address-balances-for-chain
description: Validate address balances for a chain — checks balance correctness against token_transfers, enriched view quality, supply aggregation sanity, and legacy comparison
argument-hint: "<chain_name> (e.g., tempo, ethereum, arbitrum)"
---

# Validate Address Balances for Chain

Run after `/enable-address-balances-for-chain <chain>` to validate data correctness.

**Prerequisites:**
- Chain is enabled in `address_balances_enabled_chains()` gate
- Both `GOLD.EVM.ADDRESS_BALANCES` and `GOLD.EVM.ADDRESS_BALANCES_MERGE` have data for the chain
- `GOLD.EVM.TOKEN_TRANSFERS` has data for the chain (upstream source)

**Table locations:**
- Nextgen base: `GOLD.EVM.ADDRESS_BALANCES`, `GOLD.EVM.ADDRESS_BALANCES_MERGE`
- Nextgen views: `GOLD.EVM.VW_ADDRESS_BALANCES_ENRICHED`, `GOLD.EVM.VW_ADDRESS_BALANCES_LABELED`, `GOLD.EVM.VW_CURRENT_BALANCES`
- Nextgen upstream: `GOLD.EVM.TOKEN_TRANSFERS`
- Nextgen dims: `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS`, `GOLD.COINGECKO_TOKEN_CONTRACTS.CONTRACT_METADATA`
- Legacy address balances: `PC_DBT_DB.PROD.FACT_{CHAIN}_ADDRESS_BALANCES_BY_TOKEN` or `PC_DBT_DB.PROD.FACT_{CHAIN}_ADDRESS_BALANCES`
- Legacy stablecoin balances: `PC_DBT_DB.PROD.FACT_{CHAIN}_STABLECOIN_BALANCES`

**Snowflake connection:** Use `snow sql -c dbt --warehouse NEXTGEN_EVM_SMALL` for all queries. For larger chains use `NEXTGEN_EVM_MEDIUM`.

**Output:** Validation report at `nextgen_dbt/documentation/address_balances_rollout/{chain}_validation.md`

---

## Phase 1: Coverage

Check date range, row counts, and completeness against upstream token_transfers.

```sql
-- 1a. Basic stats for both strategy variants
SELECT 'delete+insert' as strategy,
       COUNT(*) as row_count,
       COUNT(DISTINCT address) as unique_addresses,
       COUNT(DISTINCT contract_address) as unique_contracts,
       COUNT(DISTINCT block_date) as unique_dates,
       MIN(block_date) as earliest,
       MAX(block_date) as latest,
       SUM(transfer_count) as total_transfers
FROM GOLD.EVM.ADDRESS_BALANCES
WHERE chain = '{chain}'
UNION ALL
SELECT 'merge', COUNT(*), COUNT(DISTINCT address), COUNT(DISTINCT contract_address),
       COUNT(DISTINCT block_date), MIN(block_date), MAX(block_date), SUM(transfer_count)
FROM GOLD.EVM.ADDRESS_BALANCES_MERGE
WHERE chain = '{chain}';
```

```sql
-- 1b. Compare date range against token_transfers
SELECT
    'token_transfers' as source, COUNT(*) as row_count,
    MIN(block_date) as earliest, MAX(block_date) as latest,
    COUNT(DISTINCT block_date) as active_dates
FROM GOLD.EVM.TOKEN_TRANSFERS WHERE chain = '{chain}'
UNION ALL
SELECT
    'address_balances', COUNT(*),
    MIN(block_date), MAX(block_date), COUNT(DISTINCT block_date)
FROM GOLD.EVM.ADDRESS_BALANCES WHERE chain = '{chain}';
```

```sql
-- 1c. Date gap check: dates in token_transfers but NOT in address_balances
SELECT tt.block_date
FROM (SELECT DISTINCT block_date FROM GOLD.EVM.TOKEN_TRANSFERS WHERE chain = '{chain}') tt
LEFT JOIN (SELECT DISTINCT block_date FROM GOLD.EVM.ADDRESS_BALANCES WHERE chain = '{chain}') ab
    ON tt.block_date = ab.block_date
WHERE ab.block_date IS NULL
ORDER BY tt.block_date
LIMIT 20;
```

**Pass criteria:**
- Both strategies have identical row counts
- Date range matches token_transfers
- Zero date gaps

---

## Phase 2: Balance Correctness

Independently compute balances from token_transfers and compare against address_balances.

```sql
-- 2a. Find addresses with multi-day activity (good test candidates)
SELECT address, contract_address, COUNT(DISTINCT block_date) as active_days
FROM GOLD.EVM.ADDRESS_BALANCES
WHERE chain = '{chain}'
GROUP BY 1, 2
HAVING active_days >= 5
ORDER BY active_days DESC
LIMIT 5;
```

For each address found, run:

```sql
-- 2b. Cross-check: independently compute balance from token_transfers
WITH flows AS (
    SELECT block_date,
           SUM(CASE WHEN to_address = '{address}' THEN amount_raw ELSE 0 END) as credits,
           SUM(CASE WHEN from_address = '{address}' THEN -amount_raw ELSE 0 END) as debits
    FROM GOLD.EVM.TOKEN_TRANSFERS
    WHERE chain = '{chain}'
      AND contract_address = '{contract}'
      AND (to_address = '{address}' OR from_address = '{address}')
    GROUP BY block_date
),
running AS (
    SELECT block_date, credits + debits as net_flow,
           SUM(credits + debits) OVER (ORDER BY block_date ROWS UNBOUNDED PRECEDING) as computed_balance
    FROM flows
)
SELECT r.block_date, r.computed_balance as from_transfers, ab.balance_raw as from_table,
       r.computed_balance - ab.balance_raw as diff
FROM running r
JOIN GOLD.EVM.ADDRESS_BALANCES ab
    ON r.block_date = ab.block_date AND ab.address = '{address}'
    AND ab.contract_address = '{contract}' AND ab.chain = '{chain}'
WHERE r.computed_balance != ab.balance_raw
LIMIT 10;
```

```sql
-- 2c. Flow arithmetic check (all rows)
SELECT SUM(CASE WHEN daily_credits_raw + daily_debits_raw != daily_net_flow_raw THEN 1 ELSE 0 END) as flow_errors,
       SUM(CASE WHEN transfer_count <= 0 THEN 1 ELSE 0 END) as zero_transfer_rows,
       SUM(CASE WHEN address = '0x0000000000000000000000000000000000000000' THEN 1 ELSE 0 END) as zero_addr_rows,
       COUNT(*) as total_rows
FROM GOLD.EVM.ADDRESS_BALANCES
WHERE chain = '{chain}';
```

```sql
-- 2d. Negative balance analysis
SELECT COUNT(*) as negative_balance_rows,
       ROUND(100.0 * COUNT(*) / (SELECT COUNT(*) FROM GOLD.EVM.ADDRESS_BALANCES WHERE chain = '{chain}'), 2) as pct
FROM GOLD.EVM.ADDRESS_BALANCES
WHERE chain = '{chain}' AND balance_raw < 0;
```

If negative balances exist, sample a few and trace the cause (expected: constructor-minted tokens sent without Transfer event from 0x0).

**Pass criteria:**
- 0 differences on cross-check for all test addresses
- 0 flow arithmetic errors
- 0 zero-address rows
- Negative balances < 5% and explainable

---

## Phase 3: Seed Gap Check

Compare legacy stablecoin_contracts against nextgen protocol_contracts. Flag any contracts in legacy but missing from nextgen. This check runs against the DIM directly (not filtered by recent activity).

```sql
-- 3a. Outer join: legacy stablecoin_contracts vs nextgen protocol_contracts
WITH legacy AS (
    SELECT symbol, contract_address, num_decimals, coingecko_id
    FROM PC_DBT_DB.PROD.FACT_{CHAIN}_STABLECOIN_CONTRACTS
),
nextgen AS (
    SELECT token_symbol, contract_address, decimals, protocol_code, asset_class
    FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
    WHERE chain = '{chain}' AND is_current = true
)
SELECT l.symbol, l.contract_address, l.num_decimals, l.coingecko_id,
       CASE WHEN n.contract_address IS NOT NULL THEN 'IN BOTH' ELSE 'LEGACY ONLY' END as status,
       n.protocol_code, n.asset_class
FROM legacy l
LEFT JOIN nextgen n ON LOWER(l.contract_address) = LOWER(n.contract_address)
ORDER BY status DESC, l.symbol;
```

If the legacy table does not exist (`SQL compilation error: Object does not exist`), skip this check and note it.

```sql
-- 3b. Reverse check: nextgen stablecoins not in legacy (new additions)
WITH legacy AS (
    SELECT contract_address FROM PC_DBT_DB.PROD.FACT_{CHAIN}_STABLECOIN_CONTRACTS
),
nextgen AS (
    SELECT token_symbol, contract_address, protocol_code
    FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
    WHERE chain = '{chain}' AND asset_class = 'stablecoin' AND is_current = true
)
SELECT n.token_symbol, n.contract_address, n.protocol_code, 'NEXTGEN ONLY' as status
FROM nextgen n
LEFT JOIN legacy l ON LOWER(n.contract_address) = LOWER(l.contract_address)
WHERE l.contract_address IS NULL;
```

**Pass criteria:**
- 0 rows with status = 'LEGACY ONLY' (all legacy stablecoins migrated to protocol_contracts)
- Any 'NEXTGEN ONLY' rows are documented (new additions, expected)
- All nextgen stablecoin entries have `asset_class = 'stablecoin'`

**If gaps found:** Document which contracts need to be added to `protocol_contracts_seed.csv` and which protocol_codes need to be added to `protocols_seed.csv`. Provide the seed CSV rows to add.

---

## Phase 4: Enriched View Validation

```sql
-- 3a. Decimals resolution coverage
SELECT
    COUNT(*) as total_rows,
    SUM(CASE WHEN balance_native IS NOT NULL THEN 1 ELSE 0 END) as has_decimals,
    ROUND(100.0 * has_decimals / total_rows, 2) as decimals_pct
FROM GOLD.EVM.VW_ADDRESS_BALANCES_ENRICHED
WHERE chain = '{chain}' AND block_date >= CURRENT_DATE - 60;
```

```sql
-- 3b. Pricing coverage
SELECT
    COUNT(*) as total_rows,
    SUM(CASE WHEN balance_usd IS NOT NULL THEN 1 ELSE 0 END) as has_price,
    ROUND(100.0 * has_price / total_rows, 2) as price_pct,
    COUNT(DISTINCT token_symbol) as distinct_symbols
FROM GOLD.EVM.VW_ADDRESS_BALANCES_ENRICHED
WHERE chain = '{chain}' AND block_date >= CURRENT_DATE - 60;
```

```sql
-- 3c. Token identity coverage
SELECT token_asset_class, COUNT(*) as row_count
FROM GOLD.EVM.VW_ADDRESS_BALANCES_ENRICHED
WHERE chain = '{chain}' AND block_date >= CURRENT_DATE - 60
GROUP BY 1
ORDER BY row_count DESC
LIMIT 10;
```

```sql
-- 3d. Reserve flag check (if protocol_contracts has reserves for this chain)
SELECT is_reserve_for_this_token, COUNT(*) as row_count
FROM GOLD.EVM.VW_ADDRESS_BALANCES_ENRICHED
WHERE chain = '{chain}' AND block_date >= CURRENT_DATE - 60
GROUP BY 1;
```

```sql
-- 3e. Current balances view: verify 1 row per position
SELECT
    COUNT(*) as total_positions,
    COUNT(DISTINCT address || '|' || contract_address) as distinct_positions,
    CASE WHEN total_positions = distinct_positions THEN 'PASS' ELSE 'FAIL' END as uniqueness_check
FROM GOLD.EVM.VW_CURRENT_BALANCES
WHERE chain = '{chain}';
```

**Pass criteria:**
- Decimals resolve for > 50% of rows (remaining are unmapped tokens)
- Pricing resolves for > 30% of rows (many small tokens lack prices)
- token_asset_class resolves where protocol_contracts has entries
- Current balances view has exactly 1 row per (address, contract)

---

## Phase 5: Supply Aggregation Sanity

Test the flow-based cumsum approach for computing total supply.

```sql
-- 4a. Pick a known stablecoin on this chain (if any)
SELECT contract_address, pc.protocol_code, pc.asset_class
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS pc
WHERE pc.chain = '{chain}' AND pc.asset_class = 'stablecoin' AND pc.is_current = true
LIMIT 5;
```

If stablecoins exist, compute supply via flow-based cumsum:

```sql
-- 4b. Flow-based total supply for a stablecoin
WITH daily_change AS (
    SELECT block_date, SUM(daily_net_flow_raw) AS net_change
    FROM GOLD.EVM.ADDRESS_BALANCES
    WHERE chain = '{chain}' AND contract_address = '{stablecoin_contract}'
    GROUP BY 1
)
SELECT block_date,
       SUM(net_change) OVER (ORDER BY block_date ROWS UNBOUNDED PRECEDING) AS total_supply_raw
FROM daily_change
ORDER BY block_date DESC
LIMIT 10;
```

```sql
-- 4c. Cross-check: sum of all current balances should equal total supply
SELECT SUM(balance_raw) as sum_of_balances
FROM GOLD.EVM.ADDRESS_BALANCES ab
WHERE chain = '{chain}' AND contract_address = '{stablecoin_contract}'
  AND (block_date, address) IN (
      SELECT MAX(block_date), address
      FROM GOLD.EVM.ADDRESS_BALANCES
      WHERE chain = '{chain}' AND contract_address = '{stablecoin_contract}'
      GROUP BY address
  );
```

Verify 4b latest value equals 4c. These should match — both are derived from the same flows.

**Pass criteria:**
- Flow-based cumsum produces a reasonable supply number (positive, not astronomically large)
- Sum-of-latest-balances matches cumsum total
- If legacy stablecoin_balances exists, compare supply on a recent date (Phase 5)

---

## Phase 6: Legacy Comparison

### Find legacy tables

```sql
-- 5a. Check which legacy tables exist for this chain
SELECT table_name, row_count, ROUND(bytes / (1024*1024*1024), 2) as size_gb
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD'
  AND (table_name ILIKE 'FACT_{chain}_ADDRESS_BALANCES%'
       OR table_name ILIKE 'FACT_{chain}_STABLECOIN_BALANCES%')
  AND table_name NOT LIKE '%TMP%'
ORDER BY table_name;
```

**If legacy tables not found:** Document this. Not all chains have legacy address balances (newer chains may only have stablecoin_balances or nothing). Provide guidance:
- Legacy address_balances model code: `models/staging/{chain}/fact_{chain}_address_balances_by_token.sql` (or `fact_{chain}_address_balances.sql`)
- Legacy stablecoin_balances model code: `models/staging/{chain}/fact_{chain}_stablecoin_balances.sql`
- Legacy macro: `macros/address_balances/address_balances_by_token.sql` or `macros/address_balances/evm_address_balances.sql`
- If models exist but tables don't, the chain was never built in legacy

### Compare address balances (if legacy exists)

```sql
-- 5b. Compare balance for specific addresses on a recent date
-- Note: legacy may use different column names (balance_token, balance_raw)
-- and different grain (block_timestamp vs block_date)
WITH nextgen AS (
    SELECT address, contract_address,
           MAX_BY(balance_raw, block_date) as balance_raw
    FROM GOLD.EVM.ADDRESS_BALANCES
    WHERE chain = '{chain}' AND block_date <= CURRENT_DATE - 1
    GROUP BY 1, 2
),
legacy AS (
    SELECT address, contract_address,
           MAX_BY(balance_token, block_timestamp) as balance_token
    FROM PC_DBT_DB.PROD.FACT_{CHAIN}_ADDRESS_BALANCES_BY_TOKEN
    WHERE 1=1  -- adjust filters as needed
    GROUP BY 1, 2
)
SELECT n.address, n.contract_address,
       n.balance_raw as nextgen_balance,
       l.balance_token as legacy_balance
FROM nextgen n
INNER JOIN legacy l ON n.address = l.address AND n.contract_address = l.contract_address
WHERE n.balance_raw != l.balance_token
ORDER BY ABS(n.balance_raw - l.balance_token) DESC
LIMIT 20;
```

**Note on expected differences:**
- Legacy sources from Flipside EZ tables or internal transfers; nextgen sources from decoded_events → token_transfers. Different extraction pipelines may yield different transfer sets.
- Legacy may include native token transfers (ETH, MATIC); nextgen address_balances is ERC-20 only (from token_transfers).
- Decimal-scaled columns (`balance_token` vs `balance_raw`) differ by definition.

### Compare stablecoin supply (if legacy exists)

Compare ALL stablecoins at once — do not cherry-pick specific tokens.

```sql
-- 5c. Compare ALL stablecoins: nextgen cumsum vs legacy supply
-- Pick a recent date where both have data (e.g., 7 days ago)
WITH nextgen_supply AS (
    SELECT contract_address,
           SUM(SUM(daily_net_flow_raw)) OVER (PARTITION BY contract_address ORDER BY block_date ROWS UNBOUNDED PRECEDING) as supply_raw
    FROM GOLD.EVM.ADDRESS_BALANCES
    WHERE chain = '{chain}'
      AND contract_address IN (
          SELECT contract_address FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
          WHERE chain = '{chain}' AND asset_class = 'stablecoin' AND is_current = true
      )
      AND block_date <= CURRENT_DATE - 7
    GROUP BY contract_address, block_date
    QUALIFY ROW_NUMBER() OVER (PARTITION BY contract_address ORDER BY block_date DESC) = 1
),
legacy_supply AS (
    SELECT contract_address, symbol, SUM(stablecoin_supply_native) as supply_native
    FROM PC_DBT_DB.PROD.FACT_{CHAIN}_STABLECOIN_BALANCES
    WHERE date = CURRENT_DATE - 7
    GROUP BY contract_address, symbol
)
SELECT l.symbol, l.contract_address,
       n.supply_raw / POW(10, 6) as nextgen_scaled,  -- adjust decimals per chain
       l.supply_native as legacy,
       ROUND(n.supply_raw / POW(10, 6) - l.supply_native, 4) as diff,
       ROUND(100.0 * (n.supply_raw / POW(10, 6) - l.supply_native) / NULLIF(l.supply_native, 0), 4) as diff_pct
FROM legacy_supply l
LEFT JOIN nextgen_supply n ON LOWER(l.contract_address) = LOWER(n.contract_address)
ORDER BY ABS(COALESCE(diff_pct, 999)) DESC;
```

**Note:** Adjust `POW(10, 6)` to match the chain's token decimals (6 for Tempo TIP-20, 18 for most EVM chains). Check `enforced_token_decimals` in `gold_chains_metadata` or use per-contract decimals from `coingecko_contract_metadata`.

Report ALL tokens in the comparison table, not just the largest. Flag any with > 1% diff.

---

## Phase 7: Triage & Report

Generate the validation report.

**Report template:**

```markdown
# Address Balances Validation: {chain}

**Date:** YYYY-MM-DD
**Validator:** Claude Code
**Status:** PASS / WARN / FAIL

## Coverage

| Metric | delete+insert | merge |
|--------|---------------|-------|
| Row count | | |
| Unique addresses | | |
| Unique contracts | | |
| Date range | | |
| Date gaps | | |

## Balance Correctness

| Check | Result |
|-------|--------|
| Cross-check vs token_transfers (N addresses) | 0 differences / N differences |
| Flow arithmetic (credits + debits = net) | 0 errors |
| Zero-address rows | 0 |
| Negative balances | N rows (X%) — expected EVM pattern |

## Enriched View

| Metric | Value |
|--------|-------|
| Decimals coverage | X% |
| Pricing coverage | X% |
| Distinct symbols | N |
| token_asset_class distribution | stablecoin: N, NULL: N, ... |
| Reserve flag | N reserve rows, N non-reserve |
| Current balances uniqueness | PASS / FAIL |

## Supply Sanity

| Token | Cumsum Supply | Sum-of-Balances | Match |
|-------|--------------|-----------------|-------|
| {stablecoin} | X | X | YES/NO |

## Legacy Comparison

| Legacy Table | Exists | Comparison |
|-------------|--------|------------|
| FACT_{CHAIN}_ADDRESS_BALANCES_BY_TOKEN | Yes/No | N addresses compared, N diffs |
| FACT_{CHAIN}_STABLECOIN_BALANCES | Yes/No | Supply diff: X |

## Triage (if issues found)

| Field | Value |
|-------|-------|
| **Severity** | CRITICAL / HIGH / LOW |
| **Root Cause** | |
| **Impact** | |
| **Fix** | |
```

Write the report to `nextgen_dbt/documentation/address_balances_rollout/{chain}_validation.md`.

---

## Phase 8: Update Rollout Overview

Read `nextgen_dbt/documentation/address_balances_rollout/00_OVERVIEW.md` and update:

1. **Rollout Status table** — update the chain's row to link the validation doc and note the final status (PASS/WARN/FAIL)
2. **Known Gaps** — add any new gaps discovered (enrichment coverage, seed gaps, negative balance patterns)
3. **Seed Gaps Found** — add any legacy-vs-nextgen contract gaps discovered in Phase 3

Keep the overview thin — one line per chain in the table, not paragraphs.
