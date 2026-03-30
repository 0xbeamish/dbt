# Token Transfers Validation: Berachain

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-29 | PASS | Full re-validation (pipeline + legacy comparison) |
| 2026-03-27 | PASS | Initial validation — full phase coverage |

**Date:** 2026-03-29
**Status:** PASS

## Coverage
- Date range: 2025-01-20 to 2026-03-26 (411 days)
- Total rows: 1,392,106,960
- Date gaps: 20 days (upstream source gaps)

## Extraction Quality (3-day window: 1,208,901 rows)
- Transfer categories: transfer 87.47%, mint 11.74%, burn 0.79%
- NULL from_address: 0, NULL to_address: 0, NULL amount_raw: 0

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 81.14% (980,910 / 1,208,901)
- Distinct symbols: 57

## Data Integrity
- NULL critical columns: All clean (0 NULLs across all critical columns)
- Duplicates: 0
- Orphan rows: 0

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers core: **PASS** (amount_raw, contract_address, from_address, to_address, block_timestamp)
- Stablecoin tests: N/A (no legacy stablecoin table)
