# Token Transfers Validation: HyperEVM

**Date:** 2026-03-25
**Status:** FAIL

## Coverage
- Date range: 2025-02-18 to 2026-03-25 (401 days)
- Total rows: 215,595,376 transfers / 215,595,376 upstream token_transfer decoded events
- Extraction filter rate: 0% filtered (exact 1:1 match between decoded_events and token_transfers)
- Date gaps: None

### Daily Row Counts (Recent 7 Days)
| Date | Upstream | Transfers | Filtered |
|------|----------|-----------|----------|
| 2026-03-25 | 29,355 | 29,355 | 0 |
| 2026-03-24 | 512,054 | 512,054 | 0 |
| 2026-03-23 | 574,439 | 574,439 | 0 |
| 2026-03-22 | 385,567 | 385,567 | 0 |
| 2026-03-21 | 263,974 | 263,974 | 0 |
| 2026-03-20 | 596,299 | 596,299 | 0 |
| 2026-03-19 | 633,731 | 633,731 | 0 |
| 2026-03-18 | 677,733 | 677,733 | 0 |

## Extraction Quality
- Transfer categories: transfer 97.04%, mint 2.02%, burn 0.94%
- Event names: Transfer 99.91%, Redeem 0.09%
- Dim rejoin verification: Clean (no event_name mismatches between token_transfers and dim)

### Note: Non-Standard Transfer Signature
54 rows in the last 3 days (39,044 total) have NULL `from_address`, `to_address`, `amount_raw`, and `source_row_hash`. These come from topic_0 `0xc817d75deaa278e988c41cf549ef38fe195ab65e0e64cd67ba47f0d185690d58` (classified as `erc20_transfer` / `token_transfer` in the dim with indexed_topic_count=2). The decode UDF fails to extract fields for this non-standard signature, producing NULL values. Found across 20+ distinct contract addresses.

## Pricing
- **Current pricing (last 3 days): 0% priced** -- pricing data for hyperevm ends at 2025-12-09
- Historical pricing (Nov 2025 window): 93.41% priced (26,501,415 / 28,369,929)
- Distinct symbols (historical): 15+ tokens with pricing
- Top tokens by USD volume (Nov 2025): kHYPE, wHYPE, USDT0, USDC, uBTC, vkHYPE, uETH, USDH
- **VW_TOKEN_TRANSFERS_ENRICHED is broken**: View compilation error `invalid identifier 'TT.AMOUNT_NATIVE'` -- the view references a column that no longer exists on the base table

### Amount Sanity (base table, last 3 days)
- Min amount_raw: 0
- Max amount_raw: 108,000,009,000,000,000,000,000,000
- Negative amounts: 0
- Zero amounts: 1,560

## Data Integrity
- **NULL critical columns (last 3 days, 1,501,415 total rows):**
  - null_tx_hash: 0
  - null_event_idx: 0
  - null_chain_id: 0
  - null_block_date: 0
  - **null_from_address: 54**
  - **null_to_address: 54**
  - **null_amount_raw: 1,759** (includes the 54 NULL-decode rows + 1,705 others)
  - null_contract_address: 0
  - null_topic_0: 0
  - **null_source_row_hash: 54**
- Duplicates: 0 (clean)
- Orphan rows: 0 (clean)
- Address validation:
  - Bad mint detection (from=zero but not categorized as mint): 0
  - **Bad burn detection (to=zero but not categorized as burn): 3** -- these are transfers where both from AND to are the zero address (`0x000...000`), correctly categorized as `mint` (from_address takes priority)
  - Bad from_address length: 0
  - Bad to_address length: 0

## Metadata
- Recency watermark (synced_through_ts): 2026-03-25 14:49:21.338
- Last synced (last_synced_at): 2026-03-25 15:33:48.934

## Legacy Comparison
- Legacy token_transfers table: **exists** (`FACT_HYPEREVM_TOKEN_TRANSFERS`, 215,280,767 rows, 2025-02-18 to 2026-03-25)
- Legacy stablecoin_transfers table: **exists** (`FACT_HYPEREVM_STABLECOIN_TRANSFERS`, 70,454,250 rows, 2025-03-14 to 2026-03-25)
- Legacy stablecoin_metrics tables: **exist** (ALL/ARTEMIS/P2P variants)
- Legacy schema: 12 columns (block_timestamp, block_number, transaction_hash, transaction_index, event_index, contract_address, from_address, to_address, amount_raw, amount_native, amount, price)
- Tests configured: skipped (report only)

## Failure Reasons
1. **NULL from_address/to_address/amount_raw/source_row_hash** on 54 rows (last 3 days) due to non-standard Transfer signature (topic_0 `0xc817d75d...`). The decode UDF cannot extract fields from this event layout.
2. **NULL amount_raw** on 1,759 rows (last 3 days) -- 1,705 additional rows beyond the 54 full-NULL rows have NULL amount_raw only.
3. **VW_TOKEN_TRANSFERS_ENRICHED view is broken** -- references `TT.AMOUNT_NATIVE` which does not exist on the base `TOKEN_TRANSFERS` table (only has `AMOUNT_RAW`). This blocks all enriched-view consumers.
4. **Pricing data gap**: DIM_DAILY_CHAIN_TOKEN_PRICES for hyperevm ends at 2025-12-09, leaving 3.5+ months unpriced.

## Recommendations
1. Investigate the non-standard Transfer signature (`0xc817d75d...`) -- either add a custom extraction path or exclude it from the token_transfer category in the dim.
2. Investigate the 1,705 rows with NULL amount_raw but non-NULL from/to addresses -- these come from multiple non-standard event signatures: Redeem (`0xe5b754fb...`, 690 rows; `0xaee47cdf...`, 555 rows; `0xbd5034ff...`, 53 rows), non-standard Transfer (`0x1b3d7edb...`, 347 rows; `0x5b21a3c6...`, 14 rows; `0xd1398bee...`, 22 rows), and others. All are cases where the decode UDF extracts from/to but not amount.
3. Fix `VW_TOKEN_TRANSFERS_ENRICHED` view definition to use the correct column name from the base table.
4. Investigate why pricing data for hyperevm stopped populating after 2025-12-09 in `DIM_DAILY_CHAIN_TOKEN_PRICES`.
