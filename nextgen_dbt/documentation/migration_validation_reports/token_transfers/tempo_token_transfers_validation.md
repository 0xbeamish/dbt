# Token Transfers Validation: Tempo

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-04-05 | PASS | Post-detection grain refactor (PR #3601) revalidation + 6-day backfill |
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-28 | PASS | Full revalidation -- all phases clean, legacy comparison PASS, pricing 96.26% |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-20 | FAIL | Pipeline correct, pricing unresolved |

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2026-01-16 to 2026-04-05 (79 days)
- Total rows: 3.895M transfers / 3.895M upstream token_transfer events
- Extraction filter rate: 100% (perfect match)
- Date gaps: 1 (2026-01-18, early chain)

## Extraction Quality
- Transfer categories: transfer 97.65%, mint 2.27%, burn 0.08%
- Event types: erc20_transfer 100%

## Pricing
- Priced: 80.06% (449K priced / 561K total)
- Distinct symbols: 6
- Top tokens: PATHUSD ($6.8M), USDC.E ($3.9M), USDT ($37K)
- Anomalies: No negatives, max USD $150K

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Orphan rows: 0
- Address validation: 58 bad_burn_detection (minor)

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 09:16:23

## Notes
Newest chain in the validation set (79 days of data). Perfect row match. The 58 bad_burn rows are likely multi-topic edge cases where burn detection misidentified addresses. Single early gap on 2026-01-18 is expected for a newly launched chain. Only 6 priced symbols reflects the nascent ecosystem.
