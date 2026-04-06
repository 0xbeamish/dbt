# Decoded Events Validation: Ethereum

**Date:** 2026-04-05
**Status:** WARN
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2015-08-08 to 2026-04-05 (3,894 days)
- Total rows: 6.65B decoded / 6.56B source (101.4% decode coverage)
- Date gaps: None

## Join Completeness
- Decoded vs dim-matchable diff: Small positive diffs on 03-29/03-30 (+52K/+75K) from override expansion, 04-01 filled (5.4M rows)
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 98.21% (1.79% failure)
- Top failing events: Swap (703,911), Withdrawal (342,538), Swap/V4 (34,481), ApprovalForAll (21,273), CommitReportAccepted (14,160)
- Event categories (top 5):
  - erc20_transfer: 71.63%
  - other: 23.64%
  - generic_swap: 2.63%
  - single_approval: 2.06%

## Data Integrity
- NULL critical columns: All clean (28.2M rows checked)
- Duplicates: 10 pairs
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
WARN due to 10 duplicate pairs. 101.4% coverage (decoded > source) is expected -- pre-decoded overrides in additional_chain_metadata generate decoded rows for events that would otherwise fail standard ABI matching. +52K/+75K diffs on 03-29/03-30 are from override expansion (new event signatures added to the override set), not pipeline issues. Longest continuous history of any chain (3,894 days from Frontier launch).
