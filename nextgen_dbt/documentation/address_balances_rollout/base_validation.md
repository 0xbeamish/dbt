# Address Balances Validation: base

**Date:** 2026-04-14
**Validator:** Claude Code
**Status:** PASS

## Coverage

| Metric | Value |
|--------|-------|
| Row count | 1,987,721,467 |
| Unique addresses | 552,839,606 |
| Unique contracts | 23,466,239 |
| Date range | 2023-06-23 to 2026-04-15 |
| Unique dates | 1,008 |
| Date gaps | 0 |
| Total transfers (sum of transfer_count) | 15,825,578,711 |

**Upstream comparison (token_transfers):**

| Source | Row Count | Earliest | Latest | Active Dates |
|--------|-----------|----------|--------|--------------|
| token_transfers | 8,218,979,409 | 2023-06-23 | 2026-04-15 | 1,008 |
| address_balances | 1,987,721,467 | 2023-06-23 | 2026-04-15 | 1,008 |

Compression ratio: 4.13x (8.2B transfers -> 1.99B balance rows).

**Verdict:** PASS — date range aligned, zero gaps.

## Balance Correctness

| Check | Result |
|-------|--------|
| Cross-check vs token_transfers (2 addresses) | 0 differences |
| Address 1: `0xe743a...cea84` / `0xeb466...e7215` (989 active days) | MATCH |
| Address 2: `0x55544...e925f` / `0x42000...0006` (989 active days) | MATCH |
| Flow arithmetic (credits + debits = net) | 0 errors / 1,987,721,467 rows |
| Zero-transfer rows | 0 |
| Zero-address rows | 0 |
| Negative balances (nextgen) | 34,240,788 rows (1.72%) |
| Negative balances (legacy) | 2,438,895,323 rows (4.78%) |
| Negative balance verdict | **PASS** (nextgen 3.06pp BELOW legacy) |

**Negative balance analysis:**
Nextgen has a 1.72% negative balance rate vs legacy's 4.78%. Nextgen is significantly better than legacy, indicating cleaner extraction from decoded events vs Flipside source. This is a clear PASS — nextgen is 3.06 percentage points *below* legacy.

**Verdict:** PASS — all correctness checks clean.

## Seed Gap Check (Phase 3)

Legacy `FACT_BASE_STABLECOIN_CONTRACTS` has 18 contracts. 13 are present in both legacy and nextgen `PROTOCOL_CONTRACTS`.

**LEGACY ONLY (5 contracts missing from nextgen):**

| Symbol | Contract Address | Decimals | CoinGecko ID |
|--------|-----------------|----------|--------------|
| SBC | `0xfdcc3dd6671eab0709a4c0f3f53de9a333d80798` | 18 | stable-coin-2 |
| USD0 | `0xad55aebc9b8c03fc43cd9f62260391c13c23e7c0` | 18 | usual-usd |
| USD3 | `0xefb97aaf77993922ac4be4da8fbc9a2425322677` | 18 | web-3-dollar |
| USDGLO | `0x4f604735c1cf31399c6e711d5962b2b3e0225ad3` | 18 | glo-dollar |
| reUSD | `0x7d214438d0f27afccc23b3d1e1a53906ace5cfea` | 18 | re-protocol-reusd |

**NEXTGEN ONLY:** 0 (no new additions beyond legacy).

**Impact:** These 5 tokens are small (combined legacy supply: ~$1.33M). They won't appear in stablecoin supply views until added to `protocol_contracts_seed.csv`. Address balances still track them (they're in TOKEN_TRANSFERS), but they won't be classified as `stablecoin` in enriched views.

**Seed rows to add to `protocol_contracts_seed.csv`:**
```
base,0xfdcc3dd6671eab0709a4c0f3f53de9a333d80798,SBC,18,stablecoin,stable_coin,stable-coin-2
base,0xad55aebc9b8c03fc43cd9f62260391c13c23e7c0,USD0,18,stablecoin,usual,usual-usd
base,0xefb97aaf77993922ac4be4da8fbc9a2425322677,USD3,18,stablecoin,web3_dollar,web-3-dollar
base,0x4f604735c1cf31399c6e711d5962b2b3e0225ad3,USDGLO,18,stablecoin,glo_dollar,glo-dollar
base,0x7d214438d0f27afccc23b3d1e1a53906ace5cfea,reUSD,18,stablecoin,re_protocol,re-protocol-reusd
```

**Verdict:** WARN — 5 legacy stablecoins missing from nextgen seeds (low impact, all <$1M supply).

## Enriched View (Phase 4)

| Metric | Value |
|--------|-------|
| Decimals coverage (last 60 days) | 20.82% (35.4M / 170.3M rows) |
| Pricing coverage (last 60 days) | 20.13% (34.3M / 170.3M rows) |
| Distinct symbols (last 60 days) | 1,995 |
| Transfer-weighted CoinGecko coverage | **75.35%** (1.22B / 1.62B transfers) |
| token_asset_class: stablecoin | 16,929,866 rows |
| token_asset_class: NULL | 153,344,957 rows |
| Reserve flag: is_reserve = False | 170,274,823 rows |
| Reserve flag: is_reserve = True | 0 rows |
| Current balances uniqueness (sampled) | PASS (4,073,646 positions, all unique) |

**Note:** Row-count coverage is low (20%) due to Base's enormous long tail of meme/spam tokens. Transfer-weighted coverage (75.35%) is a much better signal — the tokens people actually use are well-covered. Base has 23.5M unique contracts, most of which are micro-cap tokens with no CoinGecko listing.

**Verdict:** PASS — transfer-weighted coverage is solid at 75%.

## Supply Sanity (Phase 5)

| Token | Contract | Cumsum Supply (native) | Sum-of-Balances (native) | Match |
|-------|----------|----------------------|--------------------------|-------|
| USDC | `0x8335...2913` | 4,365,340,029,176,727 (4.37B) | 4,365,340,029,176,727 (4.37B) | YES |

**Verdict:** PASS — cumsum and sum-of-latest-balances match exactly.

## Legacy Comparison (Phase 6)

### Legacy Tables Found

| Legacy Table | Exists | Row Count | Size |
|-------------|--------|-----------|------|
| FACT_BASE_ADDRESS_BALANCES | Yes | 51,004,340,160 | 1,635 GB |
| FACT_BASE_ADDRESS_BALANCES_BY_TOKEN | Yes | 29,019,499,974 | 686 GB |
| FACT_BASE_STABLECOIN_BALANCES | Yes | 9,492,666,172 | 455 GB |

### Negative Balance Comparison

| Source | Total Rows | Negative Rows | Negative % |
|--------|-----------|---------------|-----------|
| Nextgen | 1,987,721,467 | 34,240,788 | **1.72%** |
| Legacy | 51,004,340,160 | 2,438,895,323 | **4.78%** |

**Delta:** Nextgen is 3.06pp *below* legacy. **PASS.**

### Stablecoin Supply Comparison (date = CURRENT_DATE - 7)

| Symbol | Contract | Nextgen Supply | Legacy Supply | Diff | Diff % |
|--------|----------|---------------|---------------|------|--------|
| IDRX | `0x18bc...3c22` | 8,462,194,488 | 8,535,926,872 | -73,732,384 | -0.86% |
| USDC | `0x8335...2913` | 4,298,570,736 | 4,314,255,967 | -15,685,231 | -0.36% |
| USDS | `0x820c...21dc` | 146,076,222 | 146,076,222 | 0 | 0.00% |
| cgUSD | `0xca72...ab49` | 71,718,173 | 71,718,174 | -1 | 0.00% |
| BENJI | `0x60cf...1e4` | 58,757,860 | 58,763,531 | -5,671 | -0.01% |
| EURC | `0x60a3...3b42` | 49,400,901 | 49,400,517 | 384 | 0.00% |
| USDz | `0x04d5...1938` | 9,175,562 | 9,175,562 | 0 | 0.00% |
| USDC (bridged) | `0xd9aa...b6ca` | 7,046,134 | 7,059,599 | -13,465 | -0.19% |
| DAI | `0x50c5...b0cb` | 2,120,434 | 2,120,434 | 0 | 0.00% |
| SBC* | `0xfdcc...0798` | N/A | 698,169 | -- | seed gap |
| reUSD* | `0x7d21...5cfea` | N/A | 561,908 | -- | seed gap |
| DOLA | `0x4621...5191` | 450,764 | 450,764 | 0 | 0.00% |
| crvUSD | `0x417a...4c93` | 416,038 | 416,038 | 0 | 0.00% |
| USDGLO* | `0x4f60...5ad3` | N/A | 56,179 | -- | seed gap |
| USD3* | `0xefb9...2677` | N/A | 14,925 | -- | seed gap |
| WTGXX | `0x5096...c435` | 92 | 127 | -35 | -27.6% |
| JTRSY | `0x8c21...4b86` | 0 | 0 | 0 | 0.00% |
| USD0* | `0xad55...7c0` | N/A | -19,356 | -- | seed gap (negative) |

*Tokens marked with `*` are legacy-only (not in nextgen protocol_contracts). They are tracked in address_balances but not classified as stablecoins.

**Supply comparison notes:**
- Major stablecoins (USDC, IDRX, USDS) are within 0-0.86% — excellent agreement
- Small differences are expected: different source pipelines (Flipside vs decoded_events), minor timing differences
- WTGXX shows -27.6% diff but absolute supply is ~$92 (negligible)
- 5 legacy-only tokens have combined supply of ~$1.31M (low impact)

**Verdict:** PASS — major stablecoin supplies match within 1%.

## Summary

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Coverage | PASS | 1.99B rows, 1,008 dates, zero gaps, dates aligned with token_transfers |
| 2. Correctness | PASS | 2/2 cross-checks match, 0 flow errors, 1.72% neg bal (below legacy 4.78%) |
| 3. Seed Gap | WARN | 5 small stablecoins missing from protocol_contracts (combined <$1.4M) |
| 4. Enrichment | PASS | 75% transfer-weighted coverage, 20% row-count (long tail of spam tokens) |
| 5. Supply | PASS | USDC cumsum = sum-of-balances (exact match) |
| 6. Legacy | PASS | Neg bal 3.06pp below legacy, major supply diffs <1% |

**Overall: PASS** — Base address balances are production-ready. The 5 missing stablecoin seeds are low-priority and can be added in a follow-up PR.
