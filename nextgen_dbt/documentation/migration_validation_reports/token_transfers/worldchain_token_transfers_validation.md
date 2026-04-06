# Token Transfers Validation: Worldchain

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | WARN | Post-detection grain refactor revalidation -- 3M extraction gap on 2026-03-24, low pricing |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking, detailed NULL analysis |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-04-05
**Status:** WARN
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-07-24 to 2026-04-05 (604 days)
- Total rows: 2.167B transfers / 2.170B upstream token_transfer events (3M extraction gap on 2026-03-24)
- Extraction filter rate: 99.86% (3M fewer in TT than upstream)
- Date gaps: 17 (early Jul - Aug 2024)

## Extraction Quality
- Transfer categories: transfer 87.28%, mint 12.45%, burn 0.27%
- Event types: erc20_transfer 99.9996%, eip223_transfer (32 rows)

## Pricing
- Priced: 45.95% (3.8M priced / 8.3M total)
- Distinct symbols: 22
- Top tokens: USDC ($16.6M), WLD ($11.7M), WBTC ($995K)
- Anomalies: 2 null amount_raw

## Data Integrity
- NULL critical columns: 2 null amount_raw
- Duplicates: 0
- Orphan rows: 0
- Address validation: 5 bad_burn

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
WARN due to extraction gap. 3M-row gap on 2026-03-24 (only 3 rows extracted vs 3M upstream token_transfer events). The high 12.45% mint rate is driven by WLD token distribution. Low pricing coverage at 45.95% needs investigation -- may indicate missing token metadata for Worldchain-native tokens. 32 eip223_transfer rows are a minor edge case. The 17 early gaps are from the chain's launch period.
