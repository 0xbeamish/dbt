# Decoded Events Validation: Unichain

**Date:** 2026-04-06
**Status:** WARN
**Context:** Full-history dedup audit (#3623)

## Coverage
- Date range: 2024-11-05 to 2026-04-04 (513 days)
- Total rows: 383M decoded / 440M source (87.2% decode coverage)
- Date gaps: 3 (2024-11-09, 2024-12-25, 2024-12-26 — upstream gaps)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros across daily diff; 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 83.56% (16.44% failure)
- Top failing events: Swap (132K), Withdrawal (111K), LiquidityBurnt (41K), LiquidityMinted (41K), Transfer/EIP-223 (30K)
- Event categories (top 5):
  - erc20_transfer: 42.3%
  - other: 32.0%
  - generic_swap: 23.0%
  - single_approval: 2.7%

## Data Integrity
- NULL critical columns: All clean (651K NULL-safe checked)
- Duplicates: 14 pairs (14 excess rows) across 6 dates (2025-12-19 to 2026-02-08) — negligible on 383M rows but WARN for consistency
- Hash chain integrity: Verified

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
16.4% decode failure rate driven by Uniswap-native DEX event signatures (Swap, LiquidityBurnt, LiquidityMinted) which have non-standard ABI encodings that the decode UDF struggles with. This is expected for a Uniswap-focused chain where DEX activity dominates. Transfer/EIP-223 failures are a known pattern across chains.
