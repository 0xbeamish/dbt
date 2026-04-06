# Decoded Events Validation: Worldchain

**Date:** 2026-04-05
**Status:** PASS
**Context:** Post-detection grain refactor (PR #3601) revalidation + 6-day backfill

## Coverage
- Date range: 2024-06-27 to 2026-04-05 (632 days)
- Total rows: 6.37B decoded / 7.32B source (87.0% decode coverage)
- Date gaps: 16 (Jun-Jul 2024 — upstream gaps from early testnet/mainnet period)

## Join Completeness
- Decoded vs dim-matchable diff: All zeros across daily diff; 04-01 filled
- Missing decoded events (last 3 days): 0
- Orphan rows: 0

## Decode Quality
- Success rate: 98.48% (1.52% failure)
- Top failing events: Swap (749K), Withdrawn (32K), Withdrawal (17K), TransferReference (7.4K), Claim (4K)
- Event categories (top 5):
  - other: 57.2%
  - erc20_transfer: 36.0%
  - single_approval: 3.9%
  - generic_swap: 2.9%
  - eip223_transfer: <0.01%

## Data Integrity
- NULL critical columns: All clean (23M NULL-safe checked)
- Duplicates: 0
- Hash chain integrity: 0 mismatches

## Metadata
- Recency watermark: synced_through_ts = 2026-04-04 20:04:49
- Last synced: 2026-04-05 08:08:22

## Notes
16 date gaps are concentrated in Jun-Jul 2024, corresponding to the early testnet/mainnet transition period. All recent data is gap-free. Worldchain is one of the highest-volume chains at 6.37B decoded rows with a strong 98.48% success rate.
