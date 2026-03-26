# Token Transfers Validation: Codex

**Date:** 2026-03-25
**Status:** PASS

## Coverage
- Date range: 2024-12-07 to 2026-03-23 (224 days with data)
- Total rows: 5,642 transfers / 5,642 upstream token_transfer decoded events
- Extraction filter rate: 0% filtered (perfect 1:1 match between upstream and token_transfers)
- Date gaps: 248 calendar days have no rows, but ALL are confirmed "no upstream data" (zero token transfer events on-chain those days). 0 days where upstream exists but token_transfers is missing. This is expected for a low-activity chain.

## Extraction Quality
- Transfer categories: transfer 79.31%, mint 13.79%, burn 6.90%
- Event names: Transfer 100% (all standard ERC-20 Transfer events)
- Dim rejoin verification: 0 mismatches between token_transfers.event_name and dim event_name

## Pricing
- **VW_TOKEN_TRANSFERS_ENRICHED is broken**: The view references `tt.amount_native`, `tt.amount_usd`, `tt.price_usd`, and `tt.token_symbol` which no longer exist on the base `GOLD.EVM.TOKEN_TRANSFERS` table (removed in PR #3496 which decoupled pricing and decimals from fact_evm_token_transfers). The view fails with: `invalid identifier 'TT.AMOUNT_NATIVE'`.
- Pricing validation could not be completed via the enriched view.

## Data Integrity
- NULL critical columns: All clean (0 NULLs across all 11 checked columns: transaction_hash, event_index, artemis_chain_id, block_date, from_address, to_address, amount_raw, contract_address, topic_0, source_row_hash)
- Duplicates: 0
- Orphan rows: 0 (all token_transfers rows have matching decoded_events parent)
- Address validation: Clean (0 bad mint detection, 0 bad burn detection, 0 bad from_address length, 0 bad to_address length)

## Metadata
- Recency watermark (synced_through_ts): 2026-03-25 14:49:21.338
- Last synced (last_synced_at): 2026-03-25 15:33:48.934

## Legacy Comparison
- Legacy token_transfers table: **exists** (`PC_DBT_DB.PROD.FACT_CODEX_TOKEN_TRANSFERS`)
  - Legacy schema: block_timestamp, block_number, transaction_hash, transaction_index, event_index, contract_address, from_address, to_address, amount_raw, amount_native, amount, price (12 columns)
  - Legacy rows: 5,663 (vs nextgen 5,642)
  - Legacy date range: 2024-12-07 to 2026-03-24 (225 distinct dates)
  - Row delta: 21 rows in legacy only, all from 2026-03-24 (legacy ran more recently for that date; nextgen max date is 2026-03-23). No nextgen-only rows. This is a timing difference, not a data discrepancy.
- Legacy stablecoin_transfers table: not found
- Legacy stablecoin_metrics table: not found
- Tests configured: skipped (legacy comparison is timing-only delta, no structural issues)

## Notes
- Codex is a low-activity chain (~5.6K total token transfers over ~15 months, ~25 transfers/day average)
- The enriched view (`VW_TOKEN_TRANSFERS_ENRICHED`) needs to be updated to reflect the schema change from PR #3496 where pricing columns (`amount_native`, `amount_usd`, `price_usd`, `token_symbol`) were removed from the base table
