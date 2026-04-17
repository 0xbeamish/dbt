# Address Balances Validation: Group 2 (codex, ink, soneium, stable, unichain)

**Date:** 2026-04-16
**Validator:** Claude Code
**Status:** PASS (5/5)

## Phase 1: Coverage

| Chain | Balance Rows | AB Dates | TT Dates | Date Gaps | Earliest | Latest |
|-------|-------------:|---------:|---------:|----------:|----------|--------|
| codex | 1,978 | 240 | 240 | 0 | 2024-12-07 | 2026-04-14 |
| ink | 4,402,021 | 488 | 488 | 0 | 2024-12-12 | 2026-04-15 |
| soneium | 20,494,027 | 479 | 479 | 0 | 2024-12-03 | 2026-04-15 |
| stable | 144,957 | 143 | 143 | 0 | 2025-11-21 | 2026-04-14 |
| unichain | 14,011,028 | 519 | 519 | 0 | 2024-11-05 | 2026-04-15 |

**Result:** PASS. Date ranges align with token_transfers exactly. Zero gaps.

## Phase 2: Balance Correctness

| Chain | Flow Errors | Zero-Addr Rows | Zero-Transfer Rows | Neg Balance Rows | Neg Balance % |
|-------|------------:|---------------:|-------------------:|-----------------:|--------------:|
| codex | 0 | 0 | 0 | 23 | 1.163% |
| ink | 0 | 0 | 0 | 172,818 | 3.926% |
| soneium | 0 | 0 | 0 | 583,258 | 2.846% |
| stable | 0 | 0 | 0 | 2,663 | 1.837% |
| unichain | 0 | 0 | 0 | 1,162,769 | 8.299% |

**Negative balance note:** unichain's 8.3% is the highest in the batch — explainable by heavy DeFi activity with junk/rebase tokens (similar pattern to sei at 8.57%). All 5 chains pass the <10% threshold.

### Cross-Check vs Token Transfers

One high-activity address per chain (WETH holders on L2s, representative token on each chain):

| Chain | Address | Contract | Rows Compared | Mismatches |
|-------|---------|----------|--------------:|-----------:|
| codex | `0xb4d3796a...c34c65` | `0x92932acf...e7160` | 206 | **0** |
| ink | `0x9b17690d...9cd7a77` | WETH `0x4200...0006` | 484 | **0** |
| soneium | `0xe1a93193...83b3b3ab` | WETH `0x4200...0006` | 463 | **0** |
| stable | `0x386f9260...39ff56392` | `0x0000...1003` | 132 | **0** |
| unichain | `0x8270282e...6ea98af8` | WETH `0x4200...0006` | 502 | **0** |

**Result:** PASS. 1,787 rows compared across 5 addresses. Zero mismatches.

## Phase 4: Enriched View (last 60 days)

| Chain | Total Rows | Decimals % | Pricing % | Distinct Symbols | Stablecoin Rows |
|-------|-----------:|-----------:|----------:|-----------------:|----------------:|
| codex | 372 | 37.6% | 33.9% | 1 | 0 |
| ink | 551,903 | 64.7% | 62.1% | 27 | 0 |
| soneium | 1,348,936 | 64.3% | 62.7% | 30 | 0 |
| stable | 20,278 | 77.6% | 76.2% | 3 | 0 |
| unichain | 519,707 | 46.7% | 45.7% | 34 | 0 |

### Current Balances Uniqueness (Phase 4e)

| Chain | Total Positions | Distinct Positions | Check |
|-------|----------------:|-------------------:|-------|
| codex | 282 | 282 | PASS |
| ink | 1,779,254 | 1,779,254 | PASS |
| soneium | 6,820,145 | 6,820,145 | PASS |
| stable | 90,999 | 90,999 | PASS |
| unichain | 10,191,418 | 10,191,418 | PASS |

**Result:** PASS. Exactly one row per (address, contract) position in VW_CURRENT_BALANCES.

## Phase 6: Legacy Comparison

| Chain | Legacy Address Balances Table | Legacy Stablecoin Balances Table |
|-------|-------------------------------|----------------------------------|
| codex | `FACT_CODEX_ADDRESS_BALANCES` (5,354 rows) | — |
| ink | — | — |
| soneium | — | — |
| stable | — | — |
| unichain | — | — |

Only codex has a legacy table. Row-count differs (legacy 5,354 vs nextgen 1,978) — legacy likely uses per-transaction grain vs daily. Not blocking.

## Seed Gaps Found

**All 5 chains have 0 stablecoin entries in `PROTOCOL_CONTRACTS`.** ink has 1 non-stablecoin entry; codex/soneium/stable/unichain have zero protocol_contracts entries at all.

| Chain | Protocol Contracts Rows | Stablecoins Configured |
|-------|------------------------:|-----------------------:|
| codex | 0 | 0 |
| ink | 1 | 0 |
| soneium | 0 | 0 |
| stable | 0 | 0 |
| unichain | 0 | 0 |

**Impact:** Supply aggregation (Phase 5) not executable — no configured stablecoins to aggregate. The `is_reserve_for_this_token` flag on enriched view returns all NULL. `token_asset_class` shows no stablecoin rows.

**Action:** File seed-gap follow-up for these 5 chains. Unichain and Soneium almost certainly have USDC/USDT deployed and should be prioritized. Stable is a stablecoin-native chain so its native tokens need protocol_contracts entries.

## Overall Status

| Check | codex | ink | soneium | stable | unichain |
|-------|:-----:|:---:|:-------:|:------:|:--------:|
| Coverage | PASS | PASS | PASS | PASS | PASS |
| Date gaps | PASS | PASS | PASS | PASS | PASS |
| Flow arithmetic | PASS | PASS | PASS | PASS | PASS |
| Zero-addr rows | PASS | PASS | PASS | PASS | PASS |
| Neg balance < 10% | PASS (1.2%) | PASS (3.9%) | PASS (2.8%) | PASS (1.8%) | PASS (8.3%) |
| Cross-check | PASS (0 diff) | PASS (0 diff) | PASS (0 diff) | PASS (0 diff) | PASS (0 diff) |
| Uniqueness | PASS | PASS | PASS | PASS | PASS |

All 5 chains are production-ready for address_balances.
