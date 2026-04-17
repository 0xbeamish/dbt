# Address Balances Enablement: Group 2 (Small Chains)

**Date:** 2026-04-16
**Operator:** Claude Code
**Chains:** codex, ink, soneium, stable, unichain

## Preflight

| Chain | Transfers | Date Range | Days |
|-------|-----------|------------|------|
| codex | 5,946 | 2024-12-07 → 2026-04-14 | 493 |
| stable | 392,332 | 2025-11-21 → 2026-04-14 | 144 |
| ink | 50,807,751 | 2024-12-12 → 2026-04-15 | 489 |
| unichain | 165,918,650 | 2024-11-05 → 2026-04-15 | 526 |
| soneium | 425,586,543 | 2024-12-03 → 2026-04-15 | 498 |

**Total transfers:** ~643M

## Run Results

**Strategy:** delete+insert only (A/B test concluded; merge variant disabled).

| Metric | Value |
|--------|-------|
| Rows | 39,054,011 |
| Wall time | 57.2s |
| Total run time | 1 min 31s |

Auto-detection added all 5 chains to `fully_backfill_chains` on first run.

## Per-Chain Row Counts

| Chain | Balance Rows | Unique Addresses | Unique Contracts | Active Dates |
|-------|-------------:|-----------------:|-----------------:|-------------:|
| soneium | 20,494,027 | 2,175,471 | 78,951 | 479 |
| unichain | 14,011,028 | 2,879,426 | 2,268,550 | 519 |
| ink | 4,402,021 | 582,371 | 64,404 | 488 |
| stable | 144,957 | 40,764 | 541 | 143 |
| codex | 1,978 | 249 | 42 | 240 |
| **Total** | **39,054,011** | | | |

## Compression Ratios (transfers → balance rows)

| Chain | Ratio |
|-------|------:|
| codex | 3.0:1 |
| stable | 2.7:1 |
| ink | 11.5:1 |
| unichain | 11.8:1 |
| soneium | 20.8:1 |

Ink/unichain/soneium cluster matches linea (6.3x) and sei-style patterns — typical L2 compression.

## Next Steps

- [x] Validate each chain (see `group2_small_chains_validation.md`)
- [ ] Proceed to Batch 2: abstract (686M transfers — medium)
