# Address Balances Enablement: plasma

**Date:** 2026-04-10
**Operator:** Claude Code

## Preflight

| Metric | Value |
|--------|-------|
| Token transfers | 897,460,362 rows |
| Date range | 2025-09-08 to 2026-04-08 (213 days) |
| Estimated positions | ~46M (from) + ~757M (to) |

## Run Results

### Full Backfill (first run — new chain auto-detected)

| Metric | delete+insert | merge |
|--------|---------------|-------|
| Rows | 759,945,711 | 759,936,645 |
| Wall time | 314.9s (5.2min) | 348.3s (5.8min) |
| Detection | NEW CHAINS: plasma | NEW CHAINS: plasma |

Note: 9,066 row difference on full backfill (delete+insert had lookback overlap rows). Resolved after incremental run.

### Incremental (3-day lookback)

| Metric | delete+insert | merge |
|--------|---------------|-------|
| Rows staged | 37,336 | 37,336 |
| Wall time | 48.9s | 33.8s |

### Total Table State

| Metric | delete+insert | merge |
|--------|---------------|-------|
| Total rows (plasma) | 759,936,645 | 759,936,645 |
| Date range | 2025-09-08 to 2026-04-08 | 2025-09-08 to 2026-04-08 |

## Data Parity

- Row count match: YES (759,936,645 = 759,936,645)
- Sample date checks (3 dates: 2025-12-01, 2026-03-15, 2026-04-06):
  - Row counts: MATCH on all 3 dates
  - SUM(balance_raw): MATCH on all 3 dates (exact)
- Balance mismatches: 0
- Flow mismatches: 0

## Strategy Comparison

### Full Backfill
| Metric | delete+insert | merge |
|--------|---------------|-------|
| Wall time | 314.9s | 348.3s |
| Rows | 759.9M | 759.9M |

Delete+insert ~10% faster on full backfill (pure INSERT, no merge overhead).

### Incremental (3-day)
| Metric | delete+insert | merge |
|--------|---------------|-------|
| Wall time | 48.9s | 33.8s |
| Rows staged | 37,336 | 37,336 |

Merge ~31% faster on incremental. At plasma scale (760M rows), merge's row-level update is more efficient than delete+insert's partition replacement for small incremental batches.

### Observations
- Merge variant logged `BACKFILL CHAINS: plasma, plasma` (duplicate entry) — minor logging bug
- Full backfill: delete+insert faster (pure INSERT, no MERGE overhead)
- Incremental: merge faster (surgical row update vs full partition replacement)

## Next Steps

- [ ] Run `/validate-address-balances-for-chain plasma`
- [ ] If validation passes, the chain is production-ready
