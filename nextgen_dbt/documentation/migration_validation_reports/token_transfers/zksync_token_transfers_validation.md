# Token Transfers Validation: zkSync

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | FAIL | Post-detection grain refactor revalidation -- DEXTF decimal metadata error, 19.17% pricing |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated with full phase suite (Phases 1/2/4/5). Added full history coverage, watermark tracking, detailed NULL analysis |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh all 26 chains |

**Date:** 2026-04-05
**Status:** FAIL
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2023-02-15 to 2026-04-05 (1,146 days)
- Total rows: 2.166B transfers / 2.166B upstream token_transfer events
- Extraction filter rate: 100% (perfect match)
- Date gaps: None

## Extraction Quality
- Transfer categories: transfer 96.62%, mint 1.72%, burn 1.66%
- Event types: erc20_transfer 100%

## Pricing
- Priced: 19.17% (47K priced / 246K total)
- Distinct symbols: 43
- Top tokens: DEXTF ($4.587T -- CRITICAL decimal metadata error), ZK ($49.3M), USDC ($2.7M)
- Anomalies: DEXTF max USD $1.14T -- decimal metadata is wrong

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
FAIL due to critical decimal metadata error. DEXTF token at `0x9929bcac4417a21d7e6fc86f6dae1cc7f27a2e41` has incorrect decimal metadata, inflating amount_native by approximately 10^7x and producing a $1.14T max USD value and $4.587T total. This needs a decimal correction in the token metadata dimension. Additionally, pricing coverage is critically low at 19.17% -- far below acceptable thresholds. Perfect row extraction otherwise with 0 gaps across 1,146 days.
