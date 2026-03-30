# Token Transfers Validation: Base

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2023-06-23 to 2026-03-26 (989 days)
- Total rows: 8,011,765,598
- Date gaps: 19 days (upstream source gaps)

## Extraction Quality (3-day window: 26,550,193 rows)
- Transfer categories: transfer 98.12%, mint 1.53%, burn 0.35%
- NULL from_address: 133,390, NULL to_address: 133,390, NULL amount_raw: 133,423

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 75.17% (19,957,069 / 26,550,193)
- Distinct symbols: 1623

## Data Integrity
- NULL critical columns: from_address: 133,390, to_address: 133,390, amount_raw: 133,423 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **FAIL (amount_native decimal source diff)**
- Stablecoin volume: **WARN (expected — pricing source differences)**
