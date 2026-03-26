# Token Transfers Validation: Plume

**Date:** 2026-03-25
**Status:** PASS (with caveats)

## Coverage
- Date range: 2025-03-05 to 2026-03-25 (377 days with data)
- Total rows: 74,691,827 transfers / 74,691,827 upstream token_transfer decoded events
- Extraction filter rate: 0% filtered (perfect 1:1 match with upstream)
- Date gaps: 9 days, all in early March 2025 (chain genesis period)
  - 2025-03-06, 2025-03-07, 2025-03-09, 2025-03-10, 2025-03-11, 2025-03-15, 2025-03-16, 2025-03-23, 2025-03-29
  - **Root cause:** Verified these gaps exist identically in upstream `GOLD.EVM.DECODED_EVENTS` token_transfer data. On those dates, the chain had either zero decoded events (2025-03-09) or events classified as `other`/`approval` with zero token transfers. These are legitimate -- no pipeline gaps.
- Daily row counts (last 7 days): Exact match between upstream decoded_events and token_transfers, zero extraction filtering

## Extraction Quality
- Transfer categories (last 3 days):
  - transfer: 78.28%
  - mint: 16.04%
  - burn: 5.69%
- Event names: 100% `Transfer` (standard ERC-20)
- Event types: N/A -- `event_type` column not on base `TOKEN_TRANSFERS` table (lives on enriched view only)
- Transfer classifications: N/A -- `transfer_classification` column not on base table (derived in enriched view)
- Dim rejoin verification: 0 mismatches between `token_transfers.event_name` and `events_metadata.event_name`
- Unrecognized event names: None (100% standard `Transfer`)

## Pricing
- **Enriched view (`VW_TOKEN_TRANSFERS_ENRICHED`) is BROKEN** -- compilation error: `invalid identifier 'TT.AMOUNT_NATIVE'`. The base `TOKEN_TRANSFERS` table no longer has `amount_native`, `amount_usd`, `price_usd`, `token_symbol` columns after PR #3496 (decouple pricing and decimals). The `VW_TOKEN_TRANSFERS_ASOF` view is also broken (column count mismatch).
- `DIM_DAILY_CHAIN_TOKEN_PRICES` for plume: stale, last date is 2025-12-09 (3+ months behind)
- CoinGecko source (`DAILY_TOKEN_PRICES_BY_CHAIN`): 79.59% coverage (206,041 / 258,866 recent transfers), 26 distinct symbols
- Legacy table pricing: ~94.4% coverage (244,299 / 258,866 priced)
- Top tokens by transfer count (CoinGecko-priced, last 3 days):
  1. PUSD (0xdddd...6f3f) -- 105,420 transfers
  2. WPLUME (0xea23...bd1) -- 51,932 transfers
  3. USDC.e (0x78ad...913) -- 17,767 transfers
  4. NALPHA (0x593c...3db) -- 9,308 transfers
  5. USDC (0x2223...7af) -- 4,922 transfers
- Amount sanity: min_raw=0, max_raw=5e26 (valid for high-decimal tokens), 0 negative values, 776 zero-amount transfers

## Data Integrity
- NULL critical columns: **All clean** (0 NULLs across all 11 critical columns checked)
  - transaction_hash, event_index, artemis_chain_id, block_date, from_address, to_address, amount_raw, contract_address, topic_0, source_row_hash: all zero NULLs
- Duplicates: **0** (checked last 7 days on transaction_hash + event_index + artemis_chain_id)
- Orphan rows: **0** (all token_transfers rows have matching decoded_events rows, last 3 days)
- Address validation: **Clean**
  - bad_mint_detection (from=0x000...000 but not mint): 0
  - bad_burn_detection (to=0x000...000 but not burn): 0
  - bad_from_length (not 42 chars): 0
  - bad_to_length (not 42 chars): 0

## Metadata
- Recency watermark (synced_through_ts): 2026-03-25 14:49:21.338
- Last synced (last_synced_at): 2026-03-25 15:33:48.934

## Legacy Comparison
- Legacy `FACT_PLUME_TOKEN_TRANSFERS` table: **exists**
  - Schema: block_timestamp, block_number, transaction_hash, transaction_index, event_index, contract_address, from_address, to_address, amount_raw, amount_native, amount, price (12 columns)
  - Date range: 2025-03-05 to 2026-03-25 (same as nextgen)
  - Total rows: 74,684,842 (nextgen: 74,691,827 -- delta of +6,985 in nextgen)
  - Daily row counts (last 7 days): **Exact match** (0 diff on every day)
  - Historical delta likely from early chain genesis differences
- Legacy `FACT_PLUME_STABLECOIN_TRANSFERS` table: **not found**
- Legacy `FACT_PLUME_STABLECOIN_METRICS` table: **not found**
- Tests configured: Skipped (no schema alignment tests needed for nextgen)

## Action Items
1. **CRITICAL: Fix `VW_TOKEN_TRANSFERS_ENRICHED` and `VW_TOKEN_TRANSFERS_ASOF` views** -- both broken after PR #3496 removed pricing columns (`amount_native`, `amount_usd`, `price_usd`, `token_symbol`) from the base `TOKEN_TRANSFERS` table. Views still reference `tt.amount_native` etc.
2. **Fix `DIM_DAILY_CHAIN_TOKEN_PRICES` for plume** -- stale since 2025-12-09. CoinGecko source has fresh data (49 tokens). This blocks enriched pricing for all plume token transfers.
3. Date gaps are benign (chain genesis, no upstream token transfers) -- no action needed.
