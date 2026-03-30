# Token Transfers Validation: Optimism

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2021-11-11 to 2026-03-27 (1598 days)
- Total rows: 2,110,169,502
- Date gaps: None

## Extraction Quality (3-day window: 8,082,197 rows)
- Transfer categories: transfer 95.40%, mint 4.50%, burn 0.10%
- NULL from_address: 5,421, NULL to_address: 5,421, NULL amount_raw: 5,421

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 92.96% (7,513,422 / 8,082,197)
- Distinct symbols: 132

## Data Integrity
- NULL critical columns: from_address: 5,421, to_address: 5,421, amount_raw: 5,421 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **FAIL (amount_native decimal source diff)**
- Stablecoin volume: **WARN (expected — pricing source differences)**
