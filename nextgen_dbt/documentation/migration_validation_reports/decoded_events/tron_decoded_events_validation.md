# Decoded Events Validation: TRON

**Date:** 2026-03-19
**Status:** PASS (pipeline correct, but dim coverage needs improvement)

## ⚠ FLAG FOR FOLLOW-UP

Tron's decoded events are **100% erc20_transfer** — the events metadata dim only recognizes
Transfer events for tron. All other tron event types (Approval, Swap, etc.) are not in the dim.
This is because tron was not historically treated as an EVM chain. The Gold events model works
correctly (it ran in under 5 minutes on 3XL for 3.68B rows), but dim coverage needs expansion
for tron-specific event signatures.

Additionally, tron has a **6-day upstream gap** (Mar 10-15) in fact_events — this is a source
pipeline issue, not a decoded_events issue.

## Coverage
- Date range: 2018-10-11 to 2026-03-19 (2,711 days decoded / 2,818 in source)
- Total rows: 3,684,352,353 decoded / 4,829,690,096 source (76.3% decode coverage)
- Dim-matchable dates: 2,711 / 2,818 (107 early days with no dim-matchable events)
- Date gaps: 6 days (Mar 10-15, 2026) — **upstream gap in fact_events, not pipeline issue**

## Join Completeness
- Decoded vs dim-matchable diff: 0 on all 4 available recent dates
- Missing decoded events: 0
- Orphan rows: 0

## Decode Quality
- Success rate: 100.00% (0 failures)
- Event category breakdown (3-day): 100% token_transfer/erc20_transfer
  - **No other event categories** — dim needs tron-specific event signatures

## Data Integrity
- NULL critical columns: All clean (8,119,913 rows checked)
- Duplicates: 0
- Hash chain integrity: Verified (0 mismatches)

## Metadata
- Recency watermark: 2026-03-19 07:15:49.048
- Last synced: 2026-03-19 13:10:36.187
