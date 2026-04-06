# Token Transfers Validation: Optimism

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | PASS | Post-detection grain refactor (PR #3601) revalidation + 6-day backfill |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2021-11-11 to 2026-04-05 (1,607 days)
- Total rows: 2.139B transfers / 2.135B upstream token_transfer events (+3.9M historical)
- Extraction filter rate: 100%
- Date gaps: None

## Extraction Quality
- Transfer categories: transfer 98.31%, mint 1.61%, burn 0.08%
- Event types: erc20_transfer 99.98%, eip223_transfer 0.02%

## Pricing
- Priced: 83.38% (9.8M priced / 11.8M total)
- Distinct symbols: 141
- Top tokens: USDC ($27.8B), WETH ($19.3B), VELO ($3.9B)
- Anomalies: BZR artifact at $2.8B

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
Small EIP-223 transfer presence (0.02%) is expected for Optimism. BZR pricing artifact is known and consistent with other chains. NULL critical columns improved from 5,421 (Mar 29) to 0.
