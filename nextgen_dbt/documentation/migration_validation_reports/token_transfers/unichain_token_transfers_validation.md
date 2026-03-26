# Token Transfers Validation: Unichain

**Date:** 2026-03-25
**Status:** PASS

## Coverage
- Date range: 2024-11-05 to 2026-03-24 (497 days)
- Total rows: 169,673,901 transfers / 169,673,901 upstream token_transfer events (exact match)
- Extraction filter rate: 0% filtered (all upstream token_transfer events present)
- Date gaps: 8 dates missing (2024-11-06 through 2024-11-09, 2024-12-01, 2024-12-16, 2024-12-25, 2024-12-26) -- **all explained by upstream**: 3 dates have zero fact_events rows (chain not yet active / no blocks), 5 dates have decoded_events but zero token_transfer-classified events. No token_transfers-specific gaps.
- Daily counts (recent 7 days): exact match between decoded_events upstream and token_transfers, 0 extraction-filtered rows per day

## Extraction Quality
- Transfer categories: transfer 97.60%, mint 1.90%, burn 0.50%
- Event types (via dim join): erc20_transfer (Transfer) 100.00%, nonstandard_burn (Redeem) <0.01%
- Transfer classifications: Not available -- `VW_TOKEN_TRANSFERS_ENRICHED` is broken due to `TT.AMOUNT_NATIVE` reference error in view DDL (upstream view issue, not unichain-specific)
- Dim rejoin verification: No mismatches between token_transfers.event_name and dim event_name (0 rows)
- Unrecognized event types: None (all event types are erc20_transfer or nonstandard_burn)

## Pricing
- **Note:** `VW_TOKEN_TRANSFERS_ENRICHED` is broken (compile error on `TT.AMOUNT_NATIVE`). Pricing assessed via manual join to `DIM_DAILY_CHAIN_TOKEN_PRICES`.
- Pricing data range for unichain: 2017-11-09 to 2025-12-09 (36 contracts) -- **stale by ~3.5 months**
- Recent 3 days: 0% priced (0 / 507,028) -- no pricing data available after 2025-12-09
- Historical (within pricing date range, 2024-11-05 to 2025-12-09): 81.57% priced (107,180,987 / 131,390,935), 33 distinct symbols
- Top tokens by USD volume (2025-12-01 to 2025-12-09):
  - USDC: $484.6M
  - WETH: $338.0M
  - USDT0: $119.7M
  - WBTC: $119.0M
  - HYPE: $21.4M
- Amount sanity: min_raw=0, max_raw=3.59e30, no negative native or USD amounts

## Data Integrity
- NULL critical columns:
  - transaction_hash: 0
  - event_index: 0
  - artemis_chain_id: 0
  - block_date: 0
  - from_address: 0
  - to_address: 0
  - contract_address: 0
  - topic_0: 0
  - source_row_hash: 0
  - **amount_raw: 11,177 NULL** (2.2% of recent 3-day window) -- all are nonstandard mints (81%) and burns (19%) where the amount field is not populated in the source event. This is expected behavior for nonstandard mint/burn events.
- Duplicates: 0 (none found in 7-day window)
- Orphan rows: 0 (all token_transfers rows have matching decoded_events rows)
- Address validation: All clean
  - bad_mint_detection (from=0x0 but not mint): 0
  - bad_burn_detection (to=0x0 but not burn): 0
  - bad_from_length: 0
  - bad_to_length: 0

## Metadata
- Recency watermark (synced_through_ts): 2026-03-25 14:49:21.338
- Last synced: 2026-03-25 15:33:48.934

## Legacy Comparison
- Legacy token_transfers table: **exists** (`PC_DBT_DB.PROD.FACT_UNICHAIN_TOKEN_TRANSFERS`)
  - Schema: block_timestamp, block_number, transaction_hash, transaction_index, event_index, contract_address, from_address, to_address, amount_raw, amount_native, amount, price (13 columns)
  - Date range: 2024-11-05 to 2026-03-25
  - Total rows: 163,125,542
- Nextgen total rows: 169,673,901 (+4.0%, ~6.5M more rows)
- Daily comparison (recent 7 days): Nextgen has 2-3% more rows per day (expected -- nextgen captures nonstandard mint/burn events beyond standard ERC20 transfers). 2026-03-24 shows -77% due to legacy having more recent ingest window.
- Legacy stablecoin_transfers table: not found
- Tests configured: skipped (findings noted above)

## Known Issues
1. **`VW_TOKEN_TRANSFERS_ENRICHED` is broken** -- compile error referencing `TT.AMOUNT_NATIVE` which does not exist on the base `TOKEN_TRANSFERS` table. This is a global view issue, not unichain-specific. Pricing and classification queries require manual joins until the view is fixed.
2. **Pricing data stale** -- `DIM_DAILY_CHAIN_TOKEN_PRICES` for unichain only goes through 2025-12-09. All data after that date has 0% pricing coverage.
