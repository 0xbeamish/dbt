# Decoded Events Validation: Celo

**Date:** 2026-04-06
**Status:** PASS
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2020-04-22 to 2026-04-04 (2,174 days)
- Total rows: 4.82B decoded / 6.05B source (79.8% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: All zeros, 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 99.12% (0.88% failure)
- Top failing events: Swap (550,154), EventLog1 (3,002), MetadataSet (2,911), NewFeedback (1,491)
- Event categories (top 5):
  - erc20_transfer: 89.28%
  - single_approval: 6.33%
  - other: 3.44%
  - generic_swap: 0.94%

## Data Integrity
- NULL critical columns: All clean (18.9M rows checked)
- Duplicates: 7 pairs (7 excess rows) across 3 dates (2024-12-04 to 2025-04-16) — negligible on 4.82B rows
- Hash chain integrity: Verified

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
High erc20_transfer dominance (89.28%) reflects Celo's stablecoin-heavy usage pattern (cUSD, cEUR, USDT, USDC). 79.8% decode coverage is lower than average due to Celo-specific system events (epoch rewards, validator elections) that lack standard EVM ABIs. No gaps across the full 2,174-day history including the L1-to-L2 transition at block 31,056,500.
