# Token Transfers Validation: Sei

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Re-validated (Phases 1,2,4,5). Exact row parity (281M), 670 dates, 0 gaps, 1,406 NULL from/to (ABI collision, 0.38%), 0 dupes. Watermark current. |
| 2026-03-27 | PASS | Initial validation after classification refactor + full refresh |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2024-05-27 to 2026-03-27 (670 days)
- Total rows: 281,343,078
- Date gaps: None

## Extraction Quality (3-day window: 248,713 rows)
- Transfer categories: transfer 99.33%, mint 0.55%, burn 0.12%
- NULL from_address: 956, NULL to_address: 956, NULL amount_raw: 957

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 95.9% (238,520 / 248,713)
- Distinct symbols: 25

## Data Integrity
- NULL critical columns: from_address: 956, to_address: 956, amount_raw: 957 (nonstandard event extraction failures)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin transfers: **PASS**
- Stablecoin volume: **WARN (expected — pricing source differences)**
