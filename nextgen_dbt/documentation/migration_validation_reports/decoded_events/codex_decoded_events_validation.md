# Decoded Events Validation: Codex

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-10-14 to 2026-04-03 (316 days)
- Total rows: 50,112 decoded / 51,733 source (96.9% decode coverage)
- Date gaps: 220+ (sparse chain, most days have zero events)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros, 04-01 filled (17 rows)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 100%
- Top failing events: N/A
- Event categories (top 5):
  - other: 55.56%
  - erc20_transfer: 44.44%

## Data Integrity
- NULL critical columns: All clean
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
Extremely low-volume chain (~50K total decoded events over 316 days). 220+ day gaps are expected -- most days have zero on-chain events. 100% decode success rate due to simple event mix (only erc20_transfer and other categories). 04-01 backfill processed just 17 rows.
