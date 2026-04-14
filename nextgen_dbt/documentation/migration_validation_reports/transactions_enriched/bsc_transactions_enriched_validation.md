# Transactions Enriched Validation: BSC

**Date:** 2026-04-13
**Status:** PASS

## Coverage
- Date range: 2026-03-14 to 2026-04-13 (31 days, 30-day window)
- Total rows (30-day): 434,251,282
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: 93.34% (98,765,921 / 105,815,866 in 7-day window)
- Unpriced: 6.66% — 7,049,945 rows with tx_fee = 0 (BSC zero-gas system transactions), NOT missing pricing
- AVG gas_usd: $0.0205
- MEDIAN gas_usd: $0.0024
- MAX gas_usd: $9,325.51
- Negative gas_usd: 0
- Native token: BNB via gas_token_coingecko_id='binancecoin' — reasonable
- Unpriceable dates: None

## Legacy Anchor
- Legacy table: `FACT_BSC_TRANSACTIONS_V2` exists
- **Txn counts:** Exact match (0 diff) on all 7 days. Both pipelines read from Flipside BSC.
- **DAU:** Exact match (0 diff) on all 7 days.
- **Gas USD:** 0.81-3.32% drift. Matches the systematic pricing source pattern (#3719). Nextgen is sometimes higher, sometimes lower — less directional than ethereum.
- **Conclusion:** Perfect txn/DAU parity. Gas USD drift within expected pricing source tolerance.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: ~21.8% (from multi-chain survey)
- Category coverage: ~34.7%
  - NULL: 65.33%
  - staking: 14.04% (ListaDAO dominates)
  - EOA: 12.89%
  - defi: 5.98%
  - stablecoin: 1.13%
  - cefi: 0.38%
  - 9 other categories: <0.1% each
- Top apps: ListaDAO (6.26M — staking), PancakeSwap (2.20M — DEX), Transit Finance (335K), Circle (266K), BUSD (236K), Binance (66K), Bitget (55K), Uniswap (53K)
- EOA rate: 12.89% — moderate for BSC

## Data Integrity
- NULL critical columns: All clean (0 NULLs)
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 12,363 (expected)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed in 1-4s
- Data freshness: 2026-04-13 (0 days behind) — OK

## Notes
- BSC is the highest-volume chain (434M rows/30d, 105.8M/7d) — good stress test for the view
- ListaDAO staking dominates labeled transactions (6.26M txns, 14% of total) — BSC-specific staking protocol
- The 6.66% unpriced rate is entirely from tx_fee = 0 (zero-gas system transactions), same pattern as Monad
- Gas USD drift is less directional than ethereum (0.81-3.32%), suggesting the pricing source difference manifests differently per chain
- Perfect txn count and DAU parity with legacy — strongest legacy anchor match of any chain tested
