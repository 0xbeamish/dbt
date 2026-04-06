# Token Transfers Validation: Polygon

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | WARN | 12 null amount_raw + 1,245 bad_burn addresses |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |

**Date:** 2026-04-05
**Status:** WARN
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2020-05-30 to 2026-04-05 (2,113 days)
- Total rows: 10.180B transfers / 10.149B upstream token_transfer events (+30.9M historical)
- Extraction filter rate: 100%
- Date gaps: 24 (early 2020)

## Extraction Quality
- Transfer categories: transfer 96.80%, mint 2.31%, burn 0.90%
- Event types: erc20_transfer 99.99%, eip223_transfer 0.01%

## Pricing
- Priced: 63.69% (56.2M priced / 88.3M total)
- Distinct symbols: 586
- Top tokens: BZR ($4.2B -- inflated), USDC ($2.4B), USDC.E ($1.6B)
- Anomalies: BZR pricing artifact

## Data Integrity
- NULL critical columns: 12 null amount_raw
- Duplicates: 0
- Orphan rows: 0
- Address validation: 1,245 bad_burn (zero-to-zero, expected)

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
WARN due to 12 null amount_raw rows and 1,245 zero-to-zero bad_burn addresses. The bad_burn count is expected given Polygon's volume and age (10.180B rows over 2,113 days). BZR top-token ranking is a known pricing artifact. 24 early date gaps are from the chain's pre-mainnet period in 2020. Small EIP-223 presence (0.01%) is expected.
