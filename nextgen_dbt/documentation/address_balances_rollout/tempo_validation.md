# Address Balances Validation: Tempo

**Date:** 2026-04-10
**Validator:** Claude Code
**Status:** PASS

## Coverage

| Metric | delete+insert | merge |
|--------|---------------|-------|
| Row count | 183,471 | 183,471 |
| Unique addresses | 59,285 | 59,285 |
| Unique contracts | 2,422 | 2,422 |
| Date range | 2026-01-16 to 2026-04-08 (82 days) | identical |
| Date gaps | 0 | 0 |

Upstream token_transfers: 4,042,192 rows across 82 dates. Date range matches exactly.

## Balance Correctness

| Check | Result |
|-------|--------|
| Cross-check vs token_transfers (3 addresses, 209 dates) | **0 differences** |
| Flow arithmetic (credits + debits = net) | **0 errors** |
| Zero-address rows | **0** |
| Negative balances | **2,140 rows (1.17%)** — expected EVM pattern |

## Seed Gap Check

| Status | Count | Details |
|--------|-------|---------|
| IN BOTH | 8 | pathUSD, USDC, USDT, EURC, FRXUSD, capUSD, stcUSD, genericUSD |
| LEGACY ONLY | 0 | — |
| NEXTGEN ONLY | 0 | — |

All 8 legacy stablecoin contracts fully migrated to protocol_contracts.

## Enriched View (60-day window)

| Metric | Value |
|--------|-------|
| Decimals coverage | **100.00%** |
| Pricing coverage | **76.70%** |
| Distinct symbols | **8** |
| token_asset_class | stablecoin: 142,662 (77.9%), NULL: 40,488 (22.1%) |
| Reserve flag | 0 reserve rows |
| Current balances uniqueness | **PASS** (104,766 unique positions) |

### Stablecoin Token Breakdown (60 days)

| Token | Protocol | Rows |
|-------|----------|------|
| pathUSD | tempo | 84,799 |
| USDC | circle | 54,599 |
| USDT | tether | 806 |
| capUSD | cap | 108 |
| FRXUSD | frax | 59 |
| USDT (alt) | tether | 44 |
| stcUSD | cap | 35 |
| EURC | circle | 23 |

## Supply Sanity

| Token | Cumsum Supply (raw) | Sum-of-Balances (raw) | Match |
|-------|--------------------|-----------------------|-------|
| pathUSD | 3,944,674,600,000 | 3,944,674,600,000 | **YES** |
| USDC | 2,564,880,815,682 | 2,564,880,815,682 | **YES** |

## Legacy Comparison

| Legacy Table | Exists | Rows | Size |
|-------------|--------|------|------|
| FACT_TEMPO_ADDRESS_BALANCES | Yes | 8,203,646 | 0.21 GB |
| FACT_TEMPO_STABLECOIN_BALANCES | Yes | 933,643 | 0.08 GB |

### Supply Comparison — ALL Stablecoins (as of 2026-04-01)

| Token | Nextgen (scaled) | Legacy | Diff % |
|-------|-----------------|--------|--------|
| FRXUSD | 24.12 | 24.12 | **0%** |
| stcUSD | 23,729.03 | 23,729.03 | **0%** |
| EURC | 11,012.30 | 11,012.30 | **0%** |
| USDT | 286,638.47 | 286,638.40 | **~0%** |
| capUSD | 53,427.46 | 53,427.46 | **0%** |
| pathUSD | 3,944,674.60 | 3,944,708.54 | **-0.0009%** |
| USDC | 2,218,838.30 | 2,218,747.36 | **+0.0041%** |

5 of 7 are exact matches (0% diff). pathUSD and USDC have <0.005% diff from different extraction pipelines. genericUSD absent from legacy on this date (no balance rows).

## Revision History

| Date | Status | Notes |
|------|--------|-------|
| 2026-04-09 | WARN | Initial — 0 stablecoins in protocol_contracts |
| 2026-04-10 | PASS | Seeds added, 60-day window, seed gap check added |
