# Decoded Events Validation: Monad

**Date:** 2026-03-18
**Status:** PASS

## Coverage
- Date range: 2025-07-08 to 2026-03-16 (209 decoded days / 210 source days)
- Total rows: 483,756,470 decoded / 737,850,615 source (65.56% decode coverage)
- Date gaps: 43 missing dates in decoded_events (2025-07-09 to 2025-09-01), all but one (2025-08-13) are also missing from fact_events (source data gaps). One decoded-specific gap on 2025-08-13.
- Daily decoded vs dim-matchable diff: 0 on all recent dates (last 6 days verified)

## Join Completeness
- Missing decoded events: 0 (last 3 days)
- Orphan rows: 0 (last 3 days)

## Decode Quality
- Success rate: 99.88% (8,513 failures out of 7,401,650 in last 3 days)
- Top failing events (last 7 days):
  - RedeemedDelegation: 12,546
  - CommitReportAccepted: 5,792
  - Swap: 868
  - SendMessage: 701
  - LiquidityMinted: 596
  - LiquidityBurnt: 596
  - NftSettingsSet: 302
  - FulfilledOrder: 166
  - CCIPMessageSent: 75
  - IntentFinished: 60

## Event Category Breakdown (last 3 days)
| Category | Type | Count | Pct |
|----------|------|-------|-----|
| other | other | 4,681,970 | 63.26% |
| token_transfer | erc20_transfer | 1,924,771 | 26.00% |
| approval | single_approval | 435,122 | 5.88% |
| swap | generic_swap | 359,483 | 4.86% |
| approval | all_approval | 295 | 0.00% |
| token_transfer | nonstandard_burn | 9 | 0.00% |

## Data Integrity
- NULL critical columns: All clean (0 NULLs across transaction_hash, event_index, artemis_chain_id, block_date, decoded_log, decoded_log_status, source_row_hash, pre_enrichment_hash)
- Duplicates: 0 (last 7 days)
- Hash chain integrity: Verified, 0 mismatches (yesterday)

## Metadata
- Recency watermark: 2026-03-18 05:15:15.832
- Last synced: 2026-03-18 17:07:40.351
