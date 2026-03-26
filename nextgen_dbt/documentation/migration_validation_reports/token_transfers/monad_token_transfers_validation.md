# Token Transfers Validation: Monad

**Date:** 2026-03-25
**Status:** FAIL

## Coverage
- Date range: 2025-07-08 to 2026-03-23 (173 days with data)
- Total rows: 130,412,378 transfers / 130,412,378 upstream token_transfer events (100% match)
- Extraction filter rate: 0% filtered (exact 1:1 match with upstream decoded_events)
- Date gaps: **86 missing days** between 2025-07-09 and 2025-10-25
  - 43 days inherited from upstream (decoded_events also missing)
  - 43 days where upstream decoded_events has token_transfer events but token_transfers table is empty (pipeline gap)
  - Significant volume missed: dates like 2025-09-24 (85K events), 2025-09-25 (125K events), 2025-10-11 (190K events), 2025-10-14 (238K events) exist upstream but were never processed
  - All gaps are in early history (Jul-Oct 2025); recent data (Nov 2025 onward) is continuous

### Daily Row Count Comparison (Recent 7 Days)
| Date | Upstream | Token Transfers | Filtered |
|------|----------|-----------------|----------|
| 2026-03-23 | 1,123,215 | 1,123,215 | 0 |
| 2026-03-22 | 746,228 | 746,228 | 0 |
| 2026-03-21 | 538,793 | 538,793 | 0 |
| 2026-03-20 | 873,363 | 873,363 | 0 |
| 2026-03-19 | 899,571 | 899,571 | 0 |
| 2026-03-18 | 946,631 | 946,631 | 0 |

## Extraction Quality
- Transfer categories: transfer 96.64%, mint 3.02%, burn 0.34%
- Event names: Transfer 100.00%, Redeem 0.00% (26 rows)
- Transfer classifications: N/A (column not on base table; enriched view is broken -- see Pricing section)
- Dim rejoin verification: CLEAN -- no mismatches between token_transfers event_name and dim event_name
- Unrecognized event types: N/A (event_type column not on base table)
- Note: `event_type`, `event_category`, `transfer_classification` are only available on the enriched view (`VW_TOKEN_TRANSFERS_ENRICHED`), which has a compilation error (see below)

## Pricing
- **VW_TOKEN_TRANSFERS_ENRICHED is BROKEN**: View fails with `invalid identifier 'TT.AMOUNT_NATIVE'` -- the base `TOKEN_TRANSFERS` table only has `AMOUNT_RAW`, not `AMOUNT_NATIVE`. The view definition references a column that does not exist on the base table.
- Unable to assess pricing coverage, top tokens, or amount sanity through the enriched view
- Distinct contracts (base table): 6,307

### Amount Sanity (Base Table)
- NULL amount_raw: 4,027 rows (0.22% of recent 3-day window)
  - Predominantly from contract `0x188d...` (3,876 mint events) and `0xba13...` (Redeem events)
  - These are legitimately decoded events where the Transfer/Redeem emitted without a parseable amount

## Data Integrity
- NULL critical columns:
  - transaction_hash: 0
  - event_index: 0
  - artemis_chain_id: 0
  - block_date: 0
  - from_address: 0
  - to_address: 0
  - **amount_raw: 4,027** (0.22%)
  - contract_address: 0
  - topic_0: 0
  - source_row_hash: 0
- Duplicates: 0 (clean)
- Orphan rows: 0 (clean)
- Address validation:
  - Bad from_address length: 0
  - Bad to_address length: 0
  - Bad mint detection (from=0x0 not mint): 0
  - **Bad burn detection (to=0x0 not burn): 2,798** -- these are zero-to-zero transfers (from=0x0 AND to=0x0) where mint categorization takes precedence. This is expected behavior when both addresses are zero address.

## Metadata
- Recency watermark: 2026-03-25 14:49:21.338
- Last synced: 2026-03-25 15:33:48.934

## Legacy Comparison
- Legacy token_transfers table: **exists** (`FACT_MONAD_TOKEN_TRANSFERS`)
  - Date range: 2025-07-08 to 2026-03-24
  - Row count: 131,189,914
  - Schema: block_timestamp, block_number, transaction_hash, transaction_index, event_index, contract_address, from_address, to_address, amount_raw, amount_native, amount, price (12 columns)
- Legacy stablecoin_transfers table: **exists** (`FACT_MONAD_STABLECOIN_TRANSFERS`)
  - Date range: 2025-10-08 to 2026-03-24
  - Row count: 59,580,466
  - Schema: block_timestamp, date, block_number, index, tx_hash, from_address, to_address, is_mint, is_burn, amount, inflow, transfer_volume, contract_address, symbol, created_on, modified_on (16 columns)
- Legacy stablecoin_metrics tables: **exist** (`FACT_MONAD_STABLECOIN_METRICS_ALL`, `FACT_MONAD_STABLECOIN_METRICS_ARTEMIS`, `FACT_MONAD_STABLECOIN_METRICS_P2P`)

### Nextgen vs Legacy Row Counts (Recent 6 Days)
| Date | Nextgen | Legacy | Diff |
|------|---------|--------|------|
| 2026-03-23 | 1,123,215 | 1,120,796 | +2,419 |
| 2026-03-22 | 746,228 | 744,620 | +1,608 |
| 2026-03-21 | 538,793 | 537,455 | +1,338 |
| 2026-03-20 | 873,363 | 871,370 | +1,993 |
| 2026-03-19 | 899,571 | 897,102 | +2,469 |
| 2026-03-18 | 946,631 | 944,186 | +2,445 |

Nextgen consistently has ~0.2-0.3% more rows than legacy, likely due to broader event type coverage (e.g., Redeem events).

- Tests configured: skipped (report only -- legacy tables noted for future test configuration)

## FAIL Reasons

1. **Date gaps**: 86 missing days (43 inherited from upstream, 43 token_transfers-only gaps with upstream data available)
2. **NULL amount_raw**: 4,027 rows with NULL amount_raw in recent 3-day window
3. **Broken enriched view**: `VW_TOKEN_TRANSFERS_ENRICHED` fails to compile due to missing `AMOUNT_NATIVE` column on base table -- pricing validation could not be performed

## Recommended Actions

1. **Backfill early history gaps**: Run token_transfers for monad covering 2025-07-24 through 2025-10-25 to pick up the 43 dates where upstream decoded_events has data but token_transfers does not. Consider using `only_run_chains` var to scope the backfill.
2. **Fix enriched view**: The `VW_TOKEN_TRANSFERS_ENRICHED` view references `TT.AMOUNT_NATIVE` but the base `TOKEN_TRANSFERS` table only has `AMOUNT_RAW`. The view definition needs to either compute `amount_native` from `amount_raw` + decimals, or remove the reference.
3. **Investigate NULL amount_raw**: The 4,027 NULL amount_raw rows (primarily from contract `0x188d586ddcf52439676ca21a244753fa19f9ea8e`) may warrant investigation to determine if these are decode failures or genuinely zero-value events.
4. **Upstream gap backfill**: The 43 inherited upstream gaps (decoded_events missing for monad) should be addressed at the decoded_events layer.
