# Token Transfers Validation: Kaia

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | PASS | Post-detection grain refactor (PR #3601) revalidation + 6-day backfill |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Initial validation -- full phase coverage |

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2019-06-28 to 2026-04-05 (2,472 days)
- Total rows: 1.012B transfers / 1.012B upstream token_transfer events (+74K historical)
- Extraction filter rate: 100%
- Date gaps: 2 (2019-06-29, 2019-07-03 -- early chain)

## Extraction Quality
- Transfer categories: transfer 95.78%, mint 3.38%, burn 0.84%
- Event types: erc20_transfer 100%

## Pricing
- Priced: 46.90% (141K priced / 300K total)
- Distinct symbols: 3
- Top tokens: USDT ($149.5M)
- Anomalies: No negatives, max USD $9.5M

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: Clean

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
Very low pricing coverage at 46.90% with only 3 priced symbols. This is a known limitation of the pricing pipeline for Kaia -- most tokens on the chain lack CoinGecko mappings. The 2 early date gaps are from the chain's genesis period and are expected.
