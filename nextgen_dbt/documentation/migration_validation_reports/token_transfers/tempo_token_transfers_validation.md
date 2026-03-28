# Token Transfers Validation: Tempo

## Revision History
| Date | Status | Notes |
|------|--------|-------|
| 2026-03-28 | PASS | Full revalidation — all phases clean, legacy comparison PASS, pricing 96.26% |
| 2026-03-27 | PASS | Re-validated after classification refactor + full refresh all 26 chains |
| 2026-03-20 | FAIL | Pipeline correct, pricing unresolved |

**Date:** 2026-03-28
**Status:** PASS

## Coverage
- Date range: 2026-01-16 to 2026-03-27 (70 days)
- Total rows: 2,882,257 token transfers / 2,882,257 upstream decoded_events (token_transfer)
- Match: 100% — every dim-matchable token_transfer event has a corresponding token_transfers row
- Date gaps: 1 (2026-01-18) — inherited from upstream

## Extraction Quality (3-day window: 89,649 rows)
- Transfer categories: transfer 99.49%, mint 0.39%, burn 0.13%
- Event name: Transfer 100%
- NULL from_address: 0 (0.000%)
- NULL to_address: 0 (0.000%)
- NULL amount_raw: 0 (0.000%)

## Pricing (from VW_TOKEN_TRANSFERS_ENRICHED)
- Priced: 96.26% (86,299 / 89,649)
- Distinct symbols: 6
- Top tokens by USD volume:
  - pathusd: $4.01M (44,471 transfers)
  - USDT: $762.9K (59 transfers)
  - usdc.e: $696.4K (41,727 transfers)
  - capUSD: $75.5K (13 transfers)
  - stcUSD: $82 (14 transfers)
  - frxUSD: $1.33 (15 transfers)

## Data Integrity
- NULL critical columns: All clean (0 NULLs across 8 columns)
- Duplicates: 0
- Orphan rows: 0 (all token_transfers have upstream decoded_events)

## Metadata
- Recency watermark: 2026-03-26 14:15:17
- Last synced: 2026-03-27 10:22:59

## Legacy Comparison
- Token transfers: PASS (vs fact_tempo_token_transfers, 3-day lookback, amount_raw + amount_native strict match)
- Stablecoin transfers: configured (vs fact_tempo_stablecoin_transfers, 8 contracts)
- Stablecoin volume: configured (vs fact_tempo_stablecoin_metrics_all)
- Row counts: exact match on overlapping dates (✓ all days)

## Notes
- Classification refactored 2026-03-26: targeted Tether/Compound signatures only
- Gate macro removed — all chains enabled by default
- Tempo is the only chain where amount_native matches legacy exactly (same decimal source)
- Previous FAIL was due to unresolved pricing; pricing is out of scope for base table validation after PR #3496
